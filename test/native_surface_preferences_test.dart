import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
      'first launch enables native surface without changing other video choices',
      () async {
    SharedPreferences.setMockInitialValues({
      AppConstants.keyVideoMediaOverlay: true,
    });
    final storage = StorageService();
    await storage.init();
    expect(storage.getNativeVideoSurface(), isTrue);
    expect(storage.getVideoMediaOverlay(), isTrue);
  });

  for (final enabled in [false, true]) {
    test('explicit native surface choice $enabled survives restart', () async {
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService();
      await storage.init();
      await storage.setNativeVideoSurface(enabled);
      final restarted = StorageService();
      await restarted.init();
      expect(restarted.getNativeVideoSurface(), enabled);
    });
  }

  // 2026-12-05: on a phone the surface moved under each scrolled frame made a
  // scrolling page (Sports Trak, a game in the small player) jump back to the
  // top; it is for TV boxes. MainActivity uses the same default.
  group('untouched switch follows the device', () {
    for (final tv in [true, false]) {
      test(tv ? 'TV box: on' : 'phone or tablet: off', () async {
        SharedPreferences.setMockInitialValues({});
        final storage = StorageService();
        await storage.init();
        final prefs = AppPreferences(storage)..isTelevision = tv;
        expect(prefs.nativeVideoSurface, tv);
        prefs.dispose();
      });
    }

    for (final enabled in [false, true]) {
      test('a phone keeps an explicit choice ($enabled)', () async {
        SharedPreferences.setMockInitialValues(
            {AppConstants.keyNativeVideoSurface: enabled});
        final storage = StorageService();
        await storage.init();
        final prefs = AppPreferences(storage)..isTelevision = false;
        expect(prefs.nativeVideoSurface, enabled);
        prefs.dispose();
      });
    }
  });
}
