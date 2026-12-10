import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/cloud_sync.dart';
import 'package:nox_iptv/services/cloud_sync_service.dart' show isHistoryKey;
import 'package:nox_iptv/services/cloud_transfer.dart';
import 'package:nox_iptv/utils/constants.dart';

class _MemoryStore implements SyncStore {
  SyncState? state;
  @override
  Future<SyncState?> load() async => state;
  @override
  Future<void> save(SyncState? s) async => state = s;
}

/// One device's synced settings.
class _Device implements SyncData {
  _Device(this.values);
  final Map<String, Object?> values;
  final store = _MemoryStore();
  late final engine = SyncEngine(store, this, newestFirst: isHistoryKey);

  @override
  Future<Map<String, Object?>> exportForSync() async => Map.of(values);

  @override
  Future<void> applySyncChanges(
      Map<String, Object?> changed, Set<String> removed) async {
    values
      ..removeWhere((k, _) => removed.contains(k))
      ..addAll(changed);
  }

  /// What `CloudSyncService.moveTo` does: the note, the old copy, the move.
  Future<void> moveTo(SyncServer? target) async {
    values[AppConstants.keySyncHome] = {
      't': 's',
      'v': await engine.homeNote(target)
    };
    await engine.sync();
    await engine.switchTo(target, follow: false);
    await engine.sync();
  }

  /// What `CloudSyncService.syncNow` does: a sync, then follow a move.
  Future<void> syncAndFollow() async {
    await engine.sync();
    final moved = await engine.movedElsewhere();
    if (moved != null) {
      await engine.switchTo(moved.server, follow: true);
      await engine.sync();
    }
  }

  SyncServer? get server => store.state?.server;
}

Map<String, Object?> l(List<String> v) => {'t': 'l', 'v': v};
Map<String, Object?> i(int v) => {'t': 'i', 'v': v};

/// Two copies of `tools/pair_relay/relay.py`: our relay, and one standing
/// in for a Tuliprox (3.3.215 answers the same requests; its sign-in and
/// no-limit answers are in tuliprox_sync_server_test.dart). Skipped without
/// python.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final relays = <Process>[];
  final vaults = <Directory>[];
  const relayPort = 18936, tpxPort = 18937;
  late SyncServer tpx;

  Future<bool> startRelay(int port) async {
    final vault = await Directory.systemTemp.createTemp('sync_move_vault');
    vaults.add(vault);
    for (final exe in ['python3', 'python']) {
      try {
        relays.add(await Process.start(exe, [
          'tools/pair_relay/relay.py'
        ], environment: {
          'PAIR_PORT': '$port',
          'PAIR_PAGE': 'assets/pair/pair.html',
          'PAIR_VAULT_DIR': vault.path,
          'PAIR_SYNC_REQUIRE_DEVICE': '0',
        }));
        break;
      } on ProcessException {
        continue;
      }
    }
    for (var n = 0; n < 50; n++) {
      try {
        final s = await Socket.connect('127.0.0.1', port);
        s.destroy();
        return true;
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
    return false;
  }

  var ready = false;
  setUpAll(() async {
    HttpOverrides.global = null;
    ready = await startRelay(relayPort) && await startRelay(tpxPort);
    cloudTransferBase = 'http://127.0.0.1:$relayPort';
    tpx = const SyncServer('http://127.0.0.1:$tpxPort/api/sync',
        tuliprox: true,
        base: 'http://127.0.0.1:$tpxPort',
        user: 'u',
        pass: 'p');
    SyncServer.authFor = (s, {bool fresh = false}) async =>
        s.tuliprox ? {'Authorization': 'Bearer t'} : const {};
  });

  tearDownAll(() async {
    SyncServer.authFor = null;
    for (final r in relays) {
      r.kill();
    }
    for (final v in vaults) {
      await v.delete(recursive: true);
    }
  });

  Future<int> versionOn(SyncServer? server, List<int> secret) async {
    final c = await SyncClient.forSecret(secret, server: server);
    try {
      return (await c.fetch()).version;
    } finally {
      c.close();
    }
  }

  Future<int> placesOn(SyncServer? server, List<int> secret) async {
    final c = await SyncClient.forSecret(secret, server: server);
    try {
      return (await c.devices()).devices.length;
    } finally {
      c.close();
    }
  }

  test(
      'moved to the Tuliprox and back: the others follow, nothing reverts, '
      'no back and forth', () async {
    if (!ready) return markTestSkipped('python not found');
    final a = _Device({
      'fav': l(['ch1']),
      'volume': i(5),
    });
    final b = _Device({
      'fav': l(['ch9']),
    });
    final secret = newSyncSecret();
    await a.engine.start(secret);
    await a.engine.sync();
    await b.engine.start(secret);
    await b.engine.sync();
    await a.engine.sync();
    expect(await placesOn(null, secret), 2);

    // A moves it: everything goes up to the Tuliprox, A's place on our
    // relay is freed, the old copy holds the note.
    await a.moveTo(tpx);
    expect(a.server, tpx);
    expect(await versionOn(tpx, secret), greaterThan(0));
    expect(await placesOn(null, secret), 1, reason: 'A left our relay');

    // B reads the note at its next sync and follows, keeping its data.
    await b.syncAndFollow();
    expect(b.server, tpx);
    expect(b.values['fav'], l(['ch1', 'ch9']));
    expect(b.values['volume'], i(5));
    expect(await placesOn(null, secret), 0, reason: 'B left our relay too');
    expect(await b.engine.movedElsewhere(), isNull);

    // On the Tuliprox: adds and removes reach the other device.
    b.values['fav'] = l(['ch9', 'ch5']);
    await b.engine.sync();
    await a.syncAndFollow();
    expect(a.values['fav'], l(['ch9', 'ch5']));
    a.values['volume'] = i(8);
    await a.engine.sync();
    await b.syncAndFollow();
    expect(b.values['volume'], i(8));

    // A moves it back: our relay's old copy (fav ch1 + ch9, volume 5, a
    // note pointing to the Tuliprox) is replaced, not merged in.
    await a.moveTo(null);
    expect(a.server, isNull);
    expect(a.values['fav'], l(['ch9', 'ch5']));
    expect(a.values['volume'], i(8));
    expect(await a.engine.movedElsewhere(), isNull,
        reason: 'the old copy\'s note never sends A back');

    // B follows back; still the same data on both.
    await b.syncAndFollow();
    expect(b.server, isNull);
    expect(b.values['fav'], l(['ch9', 'ch5']));
    expect(b.values['volume'], i(8));
    await a.syncAndFollow();
    await b.syncAndFollow();
    expect(a.server, isNull);
    expect(b.server, isNull);
    expect(a.values['volume'], i(8));
  });

  test('a device joining on our relay (recovery code) is sent on', () async {
    if (!ready) return markTestSkipped('python not found');
    final a = _Device({
      'fav': l(['ch1'])
    });
    final secret = newSyncSecret();
    await a.engine.start(secret);
    await a.engine.sync();
    await a.moveTo(tpx);
    a.values['fav'] = l(['ch1', 'ch2']);
    await a.engine.sync();

    final c = _Device({});
    await c.engine.start(secret);
    await c.syncAndFollow();
    expect(c.server, tpx);
    expect(c.values['fav'], l(['ch1', 'ch2']),
        reason: 'what changed on the Tuliprox after the move');
  });

  test('a second device moving back follows the first one instead', () async {
    if (!ready) return markTestSkipped('python not found');
    // Both on the Tuliprox when it turns sync off: each one moves back by
    // itself (they can't read the note on the Tuliprox).
    final a = _Device({
      'fav': l(['ch1'])
    });
    final b = _Device({});
    final secret = newSyncSecret();
    await a.engine.start(secret);
    await a.engine.sync();
    await b.engine.start(secret);
    await b.engine.sync();
    await a.moveTo(tpx);
    await b.syncAndFollow();
    expect(b.server, tpx);

    await a.moveTo(null);
    a.values['fav'] = l(['ch1', 'ch7']);
    await a.engine.sync();
    // B moves back without having read A's note.
    await b.engine.switchTo(null, follow: false);
    await b.engine.sync();
    expect(b.values['fav'], l(['ch1', 'ch7']),
        reason: 'our relay\'s copy already says "here": B joins it');
    expect(
        jsonDecode((a.values[AppConstants.keySyncHome] as Map)['v'])['server'],
        isNull);
  });
}
