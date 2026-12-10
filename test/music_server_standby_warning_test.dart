import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/music_server/music_server_keep_awake.dart';
import 'package:nox_iptv/widgets/music_server_standby_warning.dart';

/// The energy warning shown when the V-Musik server switch is turned on
/// (owner, 2026-12-06).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('vespertv/music_server');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<String> calls;
  Object? hint;

  setUp(() {
    calls = [];
    hint = null;
    MusicServerKeepAwake.debugAndroid = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'standbyHint' => hint,
        'openStandbySettings' => true,
        _ => null,
      };
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    MusicServerKeepAwake.debugAndroid = null;
  });

  // The server's switch, turned on.
  Future<void> turnOn(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => showMusicServerStandbyWarning(context),
              child: const Text('switch on'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('switch on'));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'Google TV energy mode: the warning, and a button to its Energy modes',
      (tester) async {
    hint = 'low_power_standby';
    await turnOn(tester);
    expect(find.text('Keep the V-Musik server reachable'), findsOneWidget);
    expect(find.textContaining('turns its network off in standby'),
        findsOneWidget);
    expect(find.textContaining('Increased energy'), findsOneWidget);
    expect(find.text('OK'), findsOneWidget);

    await tester.tap(find.text('Open energy modes'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(calls, ['standbyHint', 'openStandbySettings']);
  });

  testWidgets('Fire TV: the warning, OK only', (tester) async {
    hint = 'fire_tv';
    await turnOn(tester);
    expect(find.textContaining('A Fire TV can stop answering'), findsOneWidget);
    expect(find.text('Open energy modes'), findsNothing);

    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(calls, ['standbyHint'], reason: 'OK opens nothing');
  });

  testWidgets('a box with no known standby problem: nothing shows',
      (tester) async {
    await turnOn(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(calls, ['standbyHint']);
  });

  testWidgets('not Android (Apple, computers): nothing asked, nothing shows',
      (tester) async {
    MusicServerKeepAwake.debugAndroid = false;
    hint = 'low_power_standby';
    await turnOn(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(calls, isEmpty);
  });

  test('the text under the switch is the warning\'s', () {
    expect(musicServerStandbyText(MusicServerStandby.lowPowerStandby),
        contains('Increased energy'));
    expect(musicServerStandbyText(MusicServerStandby.fireTv),
        startsWith('A Fire TV'));
  });
}
