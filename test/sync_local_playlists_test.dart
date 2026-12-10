import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nox_iptv/services/cloud_sync.dart';
import 'package:nox_iptv/services/cloud_sync_service.dart';
import 'package:nox_iptv/services/cloud_transfer.dart';
import 'package:nox_iptv/services/storage_service.dart';

/// Add Playlist > File (2026-12-05): a playlist read from a file copied onto
/// this device never syncs (owner: "will not work with Sync"), and a list
/// another device sends never deletes it here.

class _MemoryStore implements SyncStore {
  SyncState? state;
  @override
  Future<SyncState?> load() async => state;
  @override
  Future<void> save(SyncState? s) async => state = s;
}

/// Another device's synced preferences.
class _Device implements SyncData {
  _Device(this.values);
  final Map<String, Object?> values;
  final store = _MemoryStore();
  late final engine = SyncEngine(store, this,
      newestFirst: isHistoryKey, keepWhenMissing: (k) => k.startsWith('file:'));

  @override
  Future<Map<String, Object?>> exportForSync() async => Map.of(values);

  @override
  Future<void> applySyncChanges(
      Map<String, Object?> changed, Set<String> removed) async {
    values
      ..removeWhere((k, _) => removed.contains(k))
      ..addAll(changed);
  }
}

Map<String, Object?> s(String v) => {'t': 's', 'v': v};

List<String> ids(Object? tagged) => [
      for (final e in jsonDecode((tagged as Map)['v'] as String) as List)
        (e as Map)['id'] as String
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late File copy, usbCopy;
  late String elsewhere;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('vesper_sync_files_');
    copy = await File('${temp.path}/imported_playlists/1733-My List.m3u')
        .create(recursive: true);
    await copy.writeAsString('#EXTM3U\n#EXTINF:-1,One\nhttps://x/1\n');
    // Import from storage (before the flag): known by its copy here.
    usbCopy = await File('${temp.path}/imported_playlists/1734.m3u')
        .writeAsString('#EXTM3U\n#EXTINF:-1,Two\nhttps://x/2\n');
    // Another box's copy, synced by an older build: no such file here.
    elsewhere =
        File('${temp.path}/imported_playlists/1999-theirs.m3u').uri.toString();
  });
  tearDown(() async {
    await temp.delete(recursive: true);
  });

  Map<String, Object?> home({String name = 'Home'}) => {
        'id': 'p1',
        'name': name,
        'mode': 'm3u',
        'm3uUrl': 'https://example.com/list.m3u',
        'sortOrder': 0,
      };
  Map<String, Object?> mine() => {
        'id': 'f1',
        'name': 'My List',
        'mode': 'm3u',
        'm3uUrl': copy.uri.toString(),
        'sortOrder': 1,
        'localFile': true,
      };
  Map<String, Object?> usb() => {
        'id': 'u1',
        'name': 'USB',
        'mode': 'm3u',
        'm3uUrl': usbCopy.uri.toString(),
        'sortOrder': 2,
      };
  Map<String, Object?> theirs() => {
        'id': 'o1',
        'name': 'Other box',
        'mode': 'm3u',
        'm3uUrl': elsewhere,
        'sortOrder': 3,
      };

  test('the export leaves file playlists out; writing a sync keeps them',
      () async {
    SharedPreferences.setMockInitialValues({
      'nox_playlists': jsonEncode([home(), mine(), usb(), theirs()]),
      'nox_favorites': ['f1::one', 'p1::a'],
    });
    final storage = StorageService();
    await storage.init();
    final synced = storage.exportForSync();
    expect(ids(synced['nox_playlists']), ['p1', 'o1']);
    // The rest of the setup still goes (its per-playlist keys too).
    expect(synced['nox_favorites'], isNotNull);

    // Another device renamed Home and added a playlist: its list has none
    // of this box's files.
    await storage.applySyncChanges({
      'nox_playlists': s(jsonEncode([
        home(name: 'Home renamed'),
        {'id': 'p2', 'name': 'New', 'mode': 'xtream', 'sortOrder': 4},
      ])),
    }, const {});
    final after = storage.getPlaylists();
    expect(after.map((p) => p.id), ['p1', 'p2', 'f1', 'u1']);
    expect(after.first.name, 'Home renamed');
    final file = after.firstWhere((p) => p.id == 'f1');
    expect(file.localFile, isTrue);
    expect(file.m3uUrl, copy.uri.toString());

    // A copy of this box's entry still on the server loses to it.
    await storage.applySyncChanges({
      'nox_playlists': s(jsonEncode([
        home(),
        {...mine(), 'name': 'Old name', 'm3uUrl': elsewhere},
      ])),
    }, const {});
    final own = storage.getPlaylists().where((p) => p.id == 'f1').single;
    expect(own.name, 'My List');
    expect(own.m3uUrl, copy.uri.toString());

    // The whole list removed on the other side: the files stay.
    await storage.applySyncChanges(const {}, {'nox_playlists'});
    expect(storage.getPlaylists().map((p) => p.id), ['f1', 'u1']);
    expect(ids(storage.exportForSync()['nox_playlists']), isEmpty);
  });

  test('without file playlists the list syncs exactly as saved', () async {
    const saved = '[{"id":"p1","name":"Home","mode":"m3u"}]';
    SharedPreferences.setMockInitialValues({'nox_playlists': saved});
    final storage = StorageService();
    await storage.init();
    expect(storage.exportForSync()['nox_playlists'], s(saved));
    const incoming = '[{"id":"p1","name":"Renamed","mode":"m3u"}]';
    await storage.applySyncChanges({'nox_playlists': s(incoming)}, const {});
    expect(storage.exportForSync()['nox_playlists'], s(incoming));
  });

  group('through the relay', () {
    Process? relay;
    Directory? vault;

    setUpAll(() async {
      HttpOverrides.global = null; // the test binding fakes HTTP otherwise
      vault = await Directory.systemTemp.createTemp('sync_files_vault');
      const port = 18951;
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
          final socket = await Socket.connect('127.0.0.1', port);
          socket.destroy();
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

    test('a held playlist change keeps the file playlist at the next launch',
        () async {
      if (relay == null) return markTestSkipped('python not found');
      SharedPreferences.setMockInitialValues({
        'nox_favorites': ['p1::a'],
        'nox_playlists': jsonEncode([home(), mine()]),
      });
      final storage = StorageService();
      await storage.init();
      final store = _MemoryStore();
      final service = CloudSyncService(storage, store: store);
      await service.init();
      await service.setUp();
      final code = (await service.recoveryCode())!;

      // The other device joins: it never gets the file playlist.
      final other = _Device({});
      await other.engine.start(parseSyncRecoveryCode(code)!);
      await other.engine.sync();
      expect(ids(other.values['nox_playlists']), ['p1']);
      other.values['nox_playlists'] =
          s(jsonEncode([home(name: 'Home renamed')]));
      await other.engine.sync();

      // While the app runs, playlists wait for the next launch.
      service.startAutomatic();
      await service.syncNow();
      expect(storage.getPlaylists().first.name, 'Home');
      service.dispose();

      // Fast startup launch: the held list is written, the file stays.
      final relaunched = CloudSyncService(storage, store: store);
      await relaunched.applyHeldBeforeLoad();
      final after = storage.getPlaylists();
      expect(after.map((p) => p.name), ['Home renamed', 'My List']);
      expect(after.last.localFile, isTrue);
      expect(after.last.m3uUrl, copy.uri.toString());

      // The next round doesn't send it either.
      relaunched.startAutomatic();
      await relaunched.syncNow();
      await other.engine.sync();
      expect(ids(other.values['nox_playlists']), ['p1']);
      relaunched.dispose();
    });
  });
}
