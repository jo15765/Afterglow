// KeyMessage / keyMessageHandler are deprecated, but they are the engine's
// own way into the focus tree (as in lib/services/held_ok_repeat.dart).
// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/music/music_screen.dart';
import 'package:nox_iptv/services/held_key_swallow.dart';

/// Owner, 2026-12-05 (Fire Stick, V-Musik): "Hold up or hold down didn't
/// jump to the top menu or player pill. It simply rapids fire." A held arrow
/// reaches the app in one of three ways, depending on the remote: repeats,
/// new presses with a release Flutter makes up before each, or press,
/// release, press... The hold must come after two seconds in each, and
/// quick presses must never make one.
void main() {
  const down = LogicalKeyboardKey.arrowDown;
  const up = LogicalKeyboardKey.arrowUp;
  PhysicalKeyboardKey physical(LogicalKeyboardKey k) =>
      k == down ? PhysicalKeyboardKey.arrowDown : PhysicalKeyboardKey.arrowUp;
  KeyEvent press(LogicalKeyboardKey k) => KeyDownEvent(
      physicalKey: physical(k), logicalKey: k, timeStamp: Duration.zero);
  KeyEvent repeat(LogicalKeyboardKey k) => KeyRepeatEvent(
      physicalKey: physical(k), logicalKey: k, timeStamp: Duration.zero);
  KeyEvent release(LogicalKeyboardKey k, {bool madeUp = false}) => KeyUpEvent(
      physicalKey: physical(k),
      logicalKey: k,
      timeStamp: Duration.zero,
      synthesized: madeUp);

  group('the hold comes after two seconds', () {
    late List<String> moves;
    late MusicHoldKeys holds;
    var onScreen = true;

    setUp(() {
      moves = [];
      onScreen = true;
      holds = MusicHoldKeys(
        onDown: () {
          moves.add('down');
          return true;
        },
        onUp: () {
          moves.add('up');
          return true;
        },
        active: () => onScreen,
      );
    });
    tearDown(() => holds.detach());

    testWidgets('a remote that repeats the key', (tester) async {
      holds.handleKey(press(down));
      await tester.pump(const Duration(milliseconds: 500));
      for (var t = 500; t < 2500; t += 50) {
        holds.handleKey(repeat(down));
        await tester.pump(const Duration(milliseconds: 50));
        if (t + 50 < 2000) expect(moves, isEmpty, reason: 'at ${t + 50} ms');
      }
      expect(moves, ['down']);
      holds.handleKey(release(down));
      await tester.pump(const Duration(milliseconds: 200));
      expect(moves, ['down'], reason: 'once per hold');
    });

    testWidgets(
        'a remote whose repeats are new presses, each after a release '
        'Flutter made up (Fire Stick)', (tester) async {
      holds.handleKey(press(down));
      for (var t = 50; t <= 2500; t += 50) {
        await tester.pump(const Duration(milliseconds: 50));
        if (t < 2000) expect(moves, isEmpty, reason: 'at $t ms');
        holds.handleKey(release(down, madeUp: true));
        holds.handleKey(press(down));
      }
      expect(moves, ['down']);
      holds.handleKey(release(down));
      await tester.pump(const Duration(milliseconds: 200));
      expect(moves, ['down']);
    });

    testWidgets('a remote that repeats as press, release, press...',
        (tester) async {
      holds.handleKey(press(up));
      // Up 30 ms, released 20 ms: the two seconds end while it is released,
      // so the next press acts.
      for (var t = 0; t < 2500; t += 50) {
        await tester.pump(const Duration(milliseconds: 30));
        holds.handleKey(release(up));
        await tester.pump(const Duration(milliseconds: 20));
        holds.handleKey(press(up));
        if (t + 50 < 2000) expect(moves, isEmpty, reason: 'at ${t + 50} ms');
      }
      expect(moves, ['up']);
      holds.handleKey(release(up));
      await tester.pump(const Duration(milliseconds: 200));
      expect(moves, ['up']);
    });

    testWidgets('quick presses never make a hold', (tester) async {
      for (var i = 0; i < 20; i++) {
        holds.handleKey(press(down));
        await tester.pump(const Duration(milliseconds: 80));
        holds.handleKey(release(down));
        await tester.pump(const Duration(milliseconds: 120));
      }
      await tester.pump(const Duration(seconds: 3));
      expect(moves, isEmpty);
    });

    testWidgets('let go early: nothing, and the next press starts over',
        (tester) async {
      holds.handleKey(press(up));
      await tester.pump(const Duration(milliseconds: 500));
      for (var i = 0; i < 20; i++) {
        holds.handleKey(repeat(up));
        await tester.pump(const Duration(milliseconds: 50));
      }
      holds.handleKey(release(up));
      await tester.pump(const Duration(seconds: 1));
      expect(moves, isEmpty);

      holds.handleKey(press(up));
      await tester.pump(const Duration(milliseconds: 1900));
      expect(moves, isEmpty, reason: 'the two seconds started over');
      await tester.pump(const Duration(milliseconds: 200));
      expect(moves, ['up']);
      holds.handleKey(release(up));
      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('a made-up release with no press after it ends the hold',
        (tester) async {
      holds.handleKey(press(down));
      await tester.pump(const Duration(milliseconds: 600));
      holds.handleKey(release(down, madeUp: true));
      await tester.pump(const Duration(seconds: 2));
      expect(moves, isEmpty);
    });

    testWidgets('a page that is not on top does nothing', (tester) async {
      onScreen = false;
      holds.handleKey(press(down));
      await tester.pump(const Duration(milliseconds: 2100));
      expect(moves, isEmpty);
      holds.handleKey(release(down));
      await tester.pump(const Duration(milliseconds: 200));
    });
  });

  testWidgets(
      'through the focus tree: the list moves until two seconds, then the '
      'remote is on the player and the rest of the hold stays there',
      (tester) async {
    final rows = [
      for (var i = 0; i < 100; i++) FocusNode(debugLabel: 'row-$i')
    ];
    final mini = FocusNode(debugLabel: 'mini');
    addTearDown(() {
      for (final n in rows) {
        n.dispose();
      }
      mini.dispose();
    });
    final holds = MusicHoldKeys(
      onDown: () {
        mini.requestFocus();
        return true;
      },
      onUp: () => false,
    )..attach();
    addTearDown(holds.detach);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: SingleChildScrollView(
                child: Column(children: [
                  for (final n in rows)
                    Focus(
                        focusNode: n,
                        child: const SizedBox(height: 20, width: 200)),
                ]),
              ),
            ),
            // At the top right: Down never reaches it on its own.
            Focus(
                focusNode: mini, child: const SizedBox(height: 20, width: 100)),
          ],
        ),
      ),
    ));
    rows.first.requestFocus();
    await tester.pump();

    // The engine's way: HardwareKeyboard first, then the focus tree.
    void send(KeyEvent e) {
      HardwareKeyboard.instance.handleKeyEvent(e);
      ServicesBinding.instance.keyEventManager.keyMessageHandler
          ?.call(KeyMessage([e], null));
    }

    String? at() => FocusManager.instance.primaryFocus?.debugLabel;

    send(press(down));
    await tester.pump();
    expect(at(), 'row-1');
    for (var t = 50; t < 2000; t += 50) {
      await tester.pump(const Duration(milliseconds: 50));
      send(release(down, madeUp: true));
      send(press(down));
    }
    await tester.pump();
    expect(at(), 'row-40', reason: 'each of the remote\'s presses moved');
    await tester.pump(const Duration(milliseconds: 60));
    expect(at(), 'mini', reason: 'two seconds in');
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      send(release(down, madeUp: true));
      send(press(down));
    }
    await tester.pump();
    expect(at(), 'mini', reason: 'the rest of the hold was swallowed');
    send(release(down));
    await tester.pump(const Duration(milliseconds: 200));
    expect(at(), 'mini');
    expect(HeldKeySwallow.active, isFalse);

    send(press(down));
    await tester.pump();
    expect(at(), isNot('mini'), reason: 'a new press moves again');
    send(release(down));
    await tester.pump(const Duration(milliseconds: 200));
  });
}
