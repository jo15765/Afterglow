import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/tv_text_field_gate.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A floating TV keyboard (Google TV's Gboard) reports no size, and Back
/// closes it without a word to the app: the field stayed "typing" and Down
/// only moved its cursor, so V-Musik's suggestions were out of reach (onn
/// box, 2026-12-05; reproduced on the Android TV emulator). An arrow then
/// asks Android whether a keyboard is up.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FocusNode field, below;
  late TextEditingController controller;

  tearDown(() {
    TvTextFieldGate.debugKeyboardShown = null;
    TvTextFieldGate.debugFireOs = null;
  });

  Future<void> typing(WidgetTester tester) async {
    field = FocusNode(debugLabel: 'field');
    below = FocusNode(debugLabel: 'below');
    controller = TextEditingController();
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage)..isTelevision = true;
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: prefs,
      child: MaterialApp(
        home: Scaffold(
          body: Column(children: [
            TvTextFieldGate(
              focusNode: field,
              builder: (context, readOnly) => TextField(
                  controller: controller, focusNode: field, readOnly: readOnly),
            ),
            TextButton(
                focusNode: below, onPressed: () {}, child: const Text('B')),
          ]),
        ),
      ),
    ));
    controller.value = const TextEditingValue(
        text: 'old number sev', selection: TextSelection.collapsed(offset: 14));
    field.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select); // opens typing
    await tester.pumpAndSettle();
    expect(TvTextFieldGate.isEditing(field), isTrue);
  }

  testWidgets('keyboard gone: Down ends typing and leaves the field',
      (tester) async {
    TvTextFieldGate.debugFireOs = false;
    TvTextFieldGate.debugKeyboardShown = () async => false;
    await typing(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(TvTextFieldGate.isEditing(field), isFalse);
    expect(below.hasFocus, isTrue, reason: 'the suggestions under the field');
    expect(controller.text, 'old number sev', reason: 'nothing typed is lost');
  });

  testWidgets('keyboard still up: arrows stay with it', (tester) async {
    TvTextFieldGate.debugFireOs = false;
    TvTextFieldGate.debugKeyboardShown = () async => true;
    await typing(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(TvTextFieldGate.isEditing(field), isTrue);
    expect(field.hasPrimaryFocus, isTrue);
  });

  testWidgets("Android can't tell (before 11): as before", (tester) async {
    TvTextFieldGate.debugFireOs = false;
    TvTextFieldGate.debugKeyboardShown = () async => null;
    await typing(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(TvTextFieldGate.isEditing(field), isTrue);
  });

  testWidgets('Fire OS keeps its own handling', (tester) async {
    TvTextFieldGate.debugFireOs = true;
    var asked = false;
    TvTextFieldGate.debugKeyboardShown = () async {
      asked = true;
      return false;
    };
    await typing(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(asked, isFalse);
    expect(TvTextFieldGate.isEditing(field), isTrue);
  });

  testWidgets('a keyboard that reported its size is not asked', (tester) async {
    TvTextFieldGate.debugFireOs = false;
    var asked = false;
    TvTextFieldGate.debugKeyboardShown = () async {
      asked = true;
      return false;
    };
    await typing(tester);
    addTearDown(tester.view.reset);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(asked, isFalse, reason: 'its inset says when it closes');
    expect(TvTextFieldGate.isEditing(field), isTrue);
  });
}
