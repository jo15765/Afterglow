
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/settings/media_server_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Apple TV, build 1050 (owner's photo): on Connect a media server the
/// Connect / From phone row sat on the bottom edge and Down never brought
/// it into view (buttons don't scroll themselves into view like fields).
void main() {
  testWidgets(
      'on a 960x540 TV screen Down reaches Connect with the buttons and '
      'the note under them fully on screen', (tester) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    await tester.pumpWidget(MultiProvider(providers: [
      Provider.value(value: storage),
      ChangeNotifierProvider.value(value: prefs),
    ], child: const MaterialApp(home: MediaServerScreen())));
    await tester.pumpAndSettle();

    // Server address -> User name -> Password -> Connect.
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    final connect = find.widgetWithText(OutlinedButton, 'Connect');
    final phone = find.widgetWithText(OutlinedButton, 'From phone');
    expect(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<OutlinedButton>(),
        isNotNull,
        reason: 'Down from the password field lands on Connect');
    final screen = tester.getRect(find.byType(MaterialApp));
    for (final f in [connect, phone]) {
      final r = tester.getRect(f);
      expect(r.bottom, lessThanOrEqualTo(screen.bottom), reason: '$f');
      expect(r.top, greaterThanOrEqualTo(screen.top), reason: '$f');
    }
    final note = tester.getRect(
        find.textContaining('Your password is only sent to your server'));
    expect(note.bottom, lessThanOrEqualTo(screen.bottom + 0.5));
    // User name and Password share a line on a wide screen.
    expect(tester.getRect(find.widgetWithText(TextField, 'User name')).top,
        tester.getRect(find.widgetWithText(TextField, 'Password')).top);
  });
}
