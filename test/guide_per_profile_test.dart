import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('guide layout is per profile, falling back to the shared value',
      () async {

    SharedPreferences.setMockInitialValues({
      AppConstants.keyGuideFullVideo: true,
      AppConstants.keyGuideTransparency: 70,
    });
    final storage = StorageService();
    await storage.init();

    await storage.setActiveViewerId('wife');
    expect(storage.getGuideFullVideo(), isTrue);
    expect(storage.getGuideTransparency(), 70);

    await storage.setGuideFullVideo(false);
    await storage.setGuideTransparency(0);
    expect(storage.getGuideFullVideo(), isFalse);

    await storage.setActiveViewerId(AppConstants.mainViewerId);
    expect(storage.getGuideFullVideo(), isTrue);
    expect(storage.getGuideTransparency(), 70);
  });
}
