// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/cloud_sync.dart';
import 'package:nox_iptv/services/cloud_transfer.dart';
import 'package:nox_iptv/services/sync_merge.dart';

class _MemoryStore implements SyncStore {
  SyncState? state;
  @override
  Future<SyncState?> load() async => state;
  @override
  Future<void> save(SyncState? s) async => state = s;
}

/// One device's synced preferences. [current] = a build with the #29 fix
/// (the app's own wiring, cloud_sync_service.dart); otherwise an old build
/// without it. [dropLists] = the old non-Android export that left out
/// every string list after a restart (fixed in 1.0.74, 5231a10).
class _Device implements SyncData {
  _Device(this.values, {this.current = true});
  final Map<String, Object?> values;
  final bool current;
  bool dropLists = false;
  final store = _MemoryStore();
  late final engine = current
      ? SyncEngine(store, this,
          keepWhenMissing: (k) =>
              keepSyncListWhenMissing(k, syncViewerIds(values)),
          keepWhenServerMissing: (k, server) =>
              keepSyncListWhenMissing(k, syncViewerIds(server)))
      : SyncEngine(store, this);

  @override
  Future<Map<String, Object?>> exportForSync() async => {
        for (final e in values.entries)
          if (!dropLists || !(e.value is Map && (e.value as Map)['t'] == 'l'))
            e.key: e.value,
      };

  @override
  Future<void> applySyncChanges(
      Map<String, Object?> changed, Set<String> removed) async {
    values
      ..removeWhere((k, _) => removed.contains(k))
      ..addAll(changed);
  }
}

Map<String, Object?> l(List<String> v) => {'t': 'l', 'v': v};
Map<String, Object?> s(String v) => {'t': 's', 'v': v};
Map<String, Object?> profiles(List<String> ids) => s(jsonEncode([
      for (final id in ids) {'id': id, 'name': id}
    ]));

const hidden = 'nox_hidden_groups_1795796151107415';
const kidsHidden = 'nox_hidden_groups_1795796151107415__vp_kid1';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('keepSyncListWhenMissing', () {
    test('hidden / shown groups, hidden channels, stars and favourites', () {
      const viewers = {'main'};
      for (final key in [
        hidden,
        'nox_shown_groups_1795796151107415',
        'nox_hidden_channels_1795796151107415',
        'nox_favorited_groups_1795796151107415',
        'nox_favorites',
        'nox_favorite_series',
      ]) {
        expect(keepSyncListWhenMissing(key, viewers), isTrue, reason: key);
      }
      for (final key in [
        'nox_playlists',
        'nox_last_channel_id',
        'nox_group_order_1795796151107415_tv',
        'file:recently_played',
        'nox_hidden_groups', // the old global key
      ]) {
        expect(keepSyncListWhenMissing(key, viewers), isFalse, reason: key);
      }
    });

    test('a deleted profile\'s lists are really removed', () {
      expect(keepSyncListWhenMissing(kidsHidden, {'main', 'kid1'}), isTrue);
      expect(keepSyncListWhenMissing(kidsHidden, {'main'}), isFalse);
    });

    test('syncViewerIds reads the synced profiles, Main always', () {
      expect(syncViewerIds({}), {'main'});
      expect(
          syncViewerIds({
            'nox_viewer_profiles': profiles(['main', 'kid1'])
          }),
          {'main', 'kid1'});
    });

    test('the Send log names the key instead of <token>', () {
      expect(syncKeyLabel(hidden), 'nox_hidden_groups(playlist ..7415)');
      expect(syncKeyLabel(kidsHidden),
          'nox_hidden_groups(playlist ..7415)(profile ..kid1)');
      expect(syncKeyLabel('nox_favorites'), 'nox_favorites');
    });
  });

  group('through the relay', () {
    Process? relay;
    Directory? vault;

    setUpAll(() async {
      HttpOverrides.global = null; // the test binding fakes HTTP otherwise
      vault = await Directory.systemTemp.createTemp('sync_keep_vault');
      const port = 18947;
      for (final exe in ['python3', 'python']) {
        try {
          relay = await Process.start(exe, [
            'tools/pair_relay/relay.py'
          ], environment: {
            'PAIR_PORT': '$port',
            'PAIR_PAGE': 'assets/pair/pair.html',
            'PAIR_VAULT_DIR': vault!.path,
            'PAIR_SYNC_REQUIRE_DEVICE': '0',
          });
          break;
        } on ProcessException {
          continue;
        }
      }
      cloudTransferBase = 'http://127.0.0.1:$port';
      for (var n = 0; n < 50; n++) {
        try {
          final s = await Socket.connect('127.0.0.1', port);
          s.destroy();
          return;
        } catch (_) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
      relay?.kill();
      relay = null;
    });

    tearDownAll(() async {
      relay?.kill();
      await vault?.delete(recursive: true);
    });

    test(
        'a device that leaves its lists out no longer empties the others '
        '(GitHub #29)', () async {
      if (relay == null) return markTestSkipped('python not found');
      Map<String, Object?> setup() => {
            hidden: l(['Sports', 'Kids', 'UK']),
            'nox_favorites': l(['1795796151107415::ch1']),
            'nox_last_channel_id': s('1795796151107415::ch1'),
          };
      final mac = _Device(setup());
      final tv = _Device(setup());
      final old = _Device(setup(), current: false);
      final secret = newSyncSecret();
      for (final d in [mac, tv, old]) {
        await d.engine.start(secret);
        await d.engine.sync();
      }
      await mac.engine.sync();
      await tv.engine.sync();

      // The old build restarts: its export loses every list, and its next
      // sync uploads that as "removed".
      old.dropLists = true;
      await old.engine.sync();

      await tv.engine.sync();
      expect(tv.values[hidden], l(['Sports', 'Kids', 'UK']));
      expect(tv.values['nox_favorites'], l(['1795796151107415::ch1']));
      // TV's upload put them back: the Mac never sees them go.
      await mac.engine.sync();
      expect(mac.values[hidden], l(['Sports', 'Kids', 'UK']));
      expect(mac.values['nox_favorites'], l(['1795796151107415::ch1']));

      // A real change still travels: the Mac shows "UK" again.
      mac.values[hidden] = l(['Sports', 'Kids']);
      await mac.engine.sync();
      await tv.engine.sync();
      expect(tv.values[hidden], l(['Sports', 'Kids']));
      // An emptied list is an empty list, never a missing key.
      mac.values[hidden] = l([]);
      await mac.engine.sync();
      await tv.engine.sync();
      expect(tv.values[hidden], l([]));
    });

    test('this device\'s export missing a list does not remove it elsewhere',
        () async {
      if (relay == null) return markTestSkipped('python not found');
      final a = _Device({
        hidden: l(['Sports'])
      });
      final b = _Device({
        hidden: l(['Sports'])
      });
      final secret = newSyncSecret();
      await a.engine.start(secret);
      await a.engine.sync();
      await b.engine.start(secret);
      await b.engine.sync();
      await a.engine.sync();

      // A's own export loses the list for a moment (a read glitch).
      a.dropLists = true;
      await a.engine.sync();
      a.dropLists = false;
      await b.engine.sync();
      expect(b.values[hidden], l(['Sports']));
      expect(a.values[hidden], l(['Sports']));
    });

    test('a deleted profile\'s lists still go away on the other devices',
        () async {
      if (relay == null) return markTestSkipped('python not found');
      Map<String, Object?> setup() => {
            'nox_viewer_profiles': profiles(['main', 'kid1']),
            kidsHidden: l(['Adults']),
            hidden: l(['Sports']),
          };
      final a = _Device(setup());
      final b = _Device(setup());
      final secret = newSyncSecret();
      await a.engine.start(secret);
      await a.engine.sync();
      await b.engine.start(secret);
      await b.engine.sync();
      await a.engine.sync();

      // A deletes the kids profile (StorageService.deleteViewerData).
      a.values
        ..remove(kidsHidden)
        ..['nox_viewer_profiles'] = profiles(['main']);
      await a.engine.sync();
      await b.engine.sync();
      expect(b.values.containsKey(kidsHidden), isFalse);
      expect(b.values['nox_viewer_profiles'], profiles(['main']));
      expect(b.values[hidden], l(['Sports']));
    });
  });
}
