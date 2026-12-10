import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// WireGuard tunnels hold private keys: on Android they live in
/// `no_backup/wireguard.json`, never in the prefs Android's own backup takes
/// (owner, 2026-12-05: "Keep keys out of backups").
void main() {
  late Directory dir;
  const tunnel = {'id': 't1', 'name': 'Home', 'text': '[Interface]\n...'};
  const assigned = {'p1': 't1'};

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('wg_no_backup');
    StorageService.debugNoBackupDir = dir;
  });

  tearDown(() async {
    StorageService.debugNoBackupDir = null;
    await dir.delete(recursive: true);
  });

  File file() => File('${dir.path}/wireguard.json');

  Future<StorageService> open(Map<String, Object> prefs,
      {bool migrate = true}) async {
    SharedPreferences.setMockInitialValues(prefs);
    final storage = StorageService();
    await storage.init();
    await storage.loadWireGuard(migrate: migrate);
    return storage;
  }

  final oldPrefs = <String, Object>{
    AppConstants.keyWireGuardTunnels: jsonEncode([tunnel]),
    AppConstants.keyWireGuardPlaylists: jsonEncode(assigned),
  };

  test('tunnels kept in the prefs by older builds move to the file', () async {
    final storage = await open(oldPrefs);
    expect(storage.getWireGuardTunnels(), [tunnel]);
    expect(storage.getWireGuardPlaylists(), assigned);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(AppConstants.keyWireGuardTunnels), isFalse);
    expect(prefs.containsKey(AppConstants.keyWireGuardPlaylists), isFalse);
    final saved = jsonDecode(await file().readAsString()) as Map;
    expect(saved['tunnels'], [tunnel]);
    expect(saved['playlists'], assigned);
  });

  test('new tunnels go to the file only and come back next start', () async {
    final storage = await open({});
    // Both saves at once (PlaylistWireGuard._save awaits them in turn, other
    // paths may not): one write at a time, the file ends with both.
    await Future.wait([
      storage.setWireGuardTunnels([tunnel]),
      storage.setWireGuardPlaylists(assigned),
    ]);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(AppConstants.keyWireGuardTunnels), isFalse);
    expect(prefs.containsKey(AppConstants.keyWireGuardPlaylists), isFalse);
    expect(File('${file().path}.tmp').existsSync(), isFalse);

    final next = StorageService();
    await next.init();
    await next.loadWireGuard();
    expect(next.getWireGuardTunnels(), [tunnel]);
    expect(next.getWireGuardPlaylists(), assigned);
  });

  test('the closed-app update reads old prefs without moving them', () async {
    final storage = await open(oldPrefs, migrate: false);
    expect(storage.getWireGuardTunnels(), [tunnel]);
    expect(storage.getWireGuardPlaylists(), assigned);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(AppConstants.keyWireGuardTunnels), isTrue);
    expect(file().existsSync(), isFalse);
  });

  test('the file wins over leftover prefs, which are removed', () async {
    await file().writeAsString(jsonEncode({
      'tunnels': [
        {'id': 't2', 'name': 'Work', 'text': 'x'}
      ],
      'playlists': {'p2': 't2'},
    }));
    final storage = await open(oldPrefs);
    expect(storage.getWireGuardTunnels().single['id'], 't2');
    expect(storage.getWireGuardPlaylists(), {'p2': 't2'});
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(AppConstants.keyWireGuardTunnels), isFalse);
  });

  test('without the file folder (not Android) the prefs keep them', () async {
    StorageService.debugNoBackupDir = null;
    final storage = await open({});
    await storage.setWireGuardTunnels([tunnel]);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(AppConstants.keyWireGuardTunnels), isNotNull);
    expect(file().existsSync(), isFalse);
  });
}
