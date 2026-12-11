import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/widgets/tv_dialog_option.dart';

void main() {
  testWidgets('held OK repeats do not press the focused row', (tester) async {
    var pressed = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SimpleDialog(children: [
          TvDialogOption(
            autofocus: true,
            onPressed: () => pressed++,
            child: const Text('Remove from Favourites'),
          ),
          TvDialogOption(onPressed: () {}, child: const Text('Hide')),
        ]),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(pressed, 0);

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(pressed, 1);
  });
}
