import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/settings/debrid_settings_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/device_memory_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/settings_scaffold.dart';
import 'package:nox_iptv/widgets/tv_text_field_gate.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A text field the remote moves to shows whole, label and border too, and
/// Down from the last field brings Save into view: Settings > Debrid accounts
/// on a TV cut the token field at the floating panel's lower edge and
/// focused the TorBox field and Save out of sight (owner, 2026-12-05).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late StorageService storage;

  Future<AppPreferences> tvPrefs() async {
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    return AppPreferences(storage)..isTelevision = true;
  }

  void expectInside(Rect inner, Rect outer, String what) {
    expect(
      inner.top >= outer.top - 0.5 && inner.bottom <= outer.bottom + 0.5,
      isTrue,
      reason: '$what $inner is cut by its scrolling area $outer',
    );
  }

  /// The whole text field (decoration included) whose line has focus.
  Rect focusedField(WidgetTester tester) => tester.getRect(find.ancestor(
        of: find.byWidgetPredicate(
            (w) => w is EditableText && w.focusNode.hasPrimaryFocus),
        matching: find.byType(TextField),
      ));

  testWidgets('TV: a field reached with Down shows whole in a scrolling list',
      (tester) async {
    final prefs = await tvPrefs();
    final above = FocusNode();
    final field = FocusNode();
    addTearDown(above.dispose);
    addTearDown(field.dispose);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: prefs,
      child: MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              height: 300,
              child: ListView(children: [
                TextButton(
                    focusNode: above,
                    autofocus: true,
                    onPressed: () {},
                    child: const Text('Above')),
                const SizedBox(height: 230),
                TvTextFieldGate(
                  focusNode: field,
                  builder: (context, readOnly) => TextField(
                    focusNode: field,
                    readOnly: readOnly,
                    decoration: const InputDecoration(
                        labelText: 'Key', border: OutlineInputBorder()),
                  ),
                ),
                const SizedBox(height: 400),
              ]),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(above.hasPrimaryFocus, isTrue);
    final list = tester.getRect(find.byType(ListView));
    expect(focusedFieldOrNull(tester), isNull);
    expect(
        tester.getRect(find.byType(TextField)).bottom, greaterThan(list.bottom),
        reason: 'the field starts cut at the bottom edge');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(field.hasPrimaryFocus, isTrue);
    expectInside(focusedField(tester), list, 'the focused field');
  });

  testWidgets(
      'Debrid accounts panel: the remote going down shows each field and Save '
      'whole', (tester) async {
    DeviceTypeService.television = true;
    addTearDown(() => DeviceTypeService.television = false);
    // A 1080p TV box: 960 x 540 logical pixels.
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final prefs = await tvPrefs();
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<StorageService>.value(value: storage),
        ChangeNotifierProvider<AppPreferences>.value(value: prefs),
      ],
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: const Scaffold(
          body: SettingsFloating(child: DebridSettingsScreen()),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final list = tester.getRect(find.byType(ListView));

    Future<void> down() async {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }

    String focusedLabel() {
      final field = tester.widget<TextField>(find.ancestor(
        of: find.byWidgetPredicate(
            (w) => w is EditableText && w.focusNode.hasPrimaryFocus),
        matching: find.byType(TextField),
      ));
      return field.decoration!.labelText!;
    }

    await down(); // Open Media Hub sources -> the Real-Debrid field
    expect(focusedLabel(), 'Real-Debrid API token');
    expectInside(focusedField(tester), list, 'Real-Debrid API token');

    await down(); // the page's own Down -> TorBox
    expect(focusedLabel(), 'TorBox API key');
    expectInside(focusedField(tester), list, 'TorBox API key');

    await down(); // -> Save
    final save = find.byType(OutlinedButton);
    expect(
        tester.widget<OutlinedButton>(save).focusNode!.hasPrimaryFocus, isTrue);
    expectInside(tester.getRect(save), list, 'Save');
  });
}

Rect? focusedFieldOrNull(WidgetTester tester) {
  final f = find.ancestor(
    of: find.byWidgetPredicate(
        (w) => w is EditableText && w.focusNode.hasPrimaryFocus),
    matching: find.byType(TextField),
  );
  return f.evaluate().isEmpty ? null : tester.getRect(f);
}
