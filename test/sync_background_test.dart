import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/cloud_sync_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Counting extends CloudSyncService {
  _Counting(super.storage);
  int syncs = 0;

  @override
  Future<int> syncNow({bool pushLocal = true}) async {
    syncs++;
    return 0;
  }
}

/// Owner's Xiaomi, 2026-12-01: in the background Android cuts the app's
/// network (`blocked=APP_BACKGROUND`); the 5-minute sync failed in ~150 ms
/// and the Sync page said "Couldn't reach your Tuliprox server".
void main() {
  testWidgets('timed syncs wait while VesperTV is in the background',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final original = CloudSyncService.onScreen;
    addTearDown(() => CloudSyncService.onScreen = original);
    var onScreen = false;
    CloudSyncService.onScreen = () => onScreen;

    final sync = _Counting(storage)..startAutomatic();
    await tester.pump(const Duration(minutes: 11));
    expect(sync.syncs, 0, reason: 'two timer ticks in the background');

    onScreen = true;
    await tester.pump(const Duration(minutes: 5));
    expect(sync.syncs, 1);
    sync.dispose(); // its timer, before the test's own check
  });
}
