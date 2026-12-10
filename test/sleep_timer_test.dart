import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/sleep_timer.dart';
import 'package:nox_iptv/widgets/sleep_timer_picker.dart';

/// The player's Sleep timer (owner, 2026-12-04, from Nuvio One's list):
/// playback stops after the picked time or at the end of the programme on
/// now; a minute before, "Still watching?" offers more time.
void main() {
  setUp(() {
    SleepTimer.instance.debugReset();
    SleepTimerPrompt.debugReset();
  });
  tearDown(SleepTimer.instance.debugReset);

  // testWidgets runs on a fake clock: [tester.pump] moves both the timers
  // and `tester.binding.clock` (the timer reads its time from it).
  testWidgets('counts down, warns a minute before, stops playback at the end',
      (tester) async {
    final timer = SleepTimer.instance;
    timer.now = () => tester.binding.clock.now();
    var expired = 0;
    timer.onExpire = () async => expired++;
    timer.start(const Duration(minutes: 30));
    expect(timer.on, isTrue);
    expect(timer.choice, '30');
    expect(timer.minutesLeft.value, 30);
    await tester.pump(const Duration(minutes: 28, seconds: 59));
    expect(timer.warning.value, isFalse);
    expect(timer.minutesLeft.value, 2);
    await tester.pump(const Duration(seconds: 1));
    expect(timer.warning.value, isTrue, reason: 'the last minute');
    await tester.pump(const Duration(seconds: 59));
    expect(expired, 0);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(expired, 1);
    expect(timer.on, isFalse);
    expect(timer.warning.value, isFalse);
    expect(timer.minutesLeft.value, isNull);
  });

  testWidgets('Keep watching adds 30 minutes; Off ends it without stopping',
      (tester) async {
    final timer = SleepTimer.instance;
    timer.now = () => tester.binding.clock.now();
    var expired = 0;
    timer.onExpire = () async => expired++;
    timer.start(const Duration(minutes: 15));
    await tester.pump(const Duration(minutes: 14, seconds: 30));
    expect(timer.warning.value, isTrue);
    timer.extend();
    expect(timer.warning.value, isFalse);
    expect(timer.minutesLeft.value, 30);
    await tester.pump(const Duration(minutes: 20));
    timer.cancel();
    await tester.pump(const Duration(hours: 1));
    expect(expired, 0);
    expect(timer.on, isFalse);
  });

  testWidgets(
      'the end of the programme on now; a time already past stops at once',
      (tester) async {
    final timer = SleepTimer.instance;
    timer.now = () => tester.binding.clock.now();
    var expired = 0;
    timer.onExpire = () async => expired++;
    timer.startUntil(timer.now().add(const Duration(minutes: 42)));
    expect(timer.choice, SleepTimer.untilProgrammeEnd);
    expect(timer.minutesLeft.value, 42);
    timer.startUntil(timer.now().subtract(const Duration(seconds: 1)));
    await tester.pump();
    expect(expired, 1);
    expect(timer.on, isFalse);
  });

  test('labels', () {
    expect(sleepTimerMinutesLabel(15), '15 minutes');
    expect(sleepTimerMinutesLabel(60), '1 hour');
    expect(sleepTimerMinutesLabel(90), '1 h 30 min');
    expect(sleepTimerMinutesLabel(120), '2 hours');
    expect(sleepTimerTileLabel(null), 'Sleep');
    expect(sleepTimerTileLabel(25), 'Sleep · 25 min');
    expect(sleepTimerTileLabel(0), 'Sleep · 1 min');
  });

  Future<void> pumpPage(WidgetTester tester, Widget Function(BuildContext) b) {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    return tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(), home: Scaffold(body: Builder(builder: b))));
  }

  testWidgets('the picker: minutes, the programme end, Off', (tester) async {
    late BuildContext page;
    await pumpPage(tester, (context) {
      page = context;
      return const SizedBox();
    });
    final end = DateTime.now().add(const Duration(minutes: 37));
    showSleepTimerPicker(page, programmeEnd: end);
    await tester.pumpAndSettle();
    expect(find.text('Timer off'), findsOneWidget);
    expect(find.text('45 minutes'), findsOneWidget);
    expect(find.textContaining('End of this programme'), findsOneWidget);
    await tester.tap(find.text('45 minutes'));
    await tester.pumpAndSettle();
    expect(SleepTimer.instance.choice, '45');
    expect(SleepTimer.instance.minutesLeft.value, 45);

    // Open again: 45 is checked; the programme end replaces it.
    showSleepTimerPicker(page, programmeEnd: end);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check), findsOneWidget);
    await tester.tap(find.textContaining('End of this programme'));
    await tester.pumpAndSettle();
    expect(SleepTimer.instance.choice, SleepTimer.untilProgrammeEnd);

    showSleepTimerPicker(page);
    await tester.pumpAndSettle();
    expect(find.textContaining('End of this programme'), findsNothing,
        reason: 'no guide for this one');
    await tester.tap(find.text('Timer off'));
    await tester.pumpAndSettle();
    expect(SleepTimer.instance.on, isFalse);
  });

  testWidgets('Still watching?: Keep watching (focused) adds time',
      (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        navigatorKey: navigator,
        theme: ThemeData.dark(),
        home: const Scaffold(body: SizedBox())));
    final timer = SleepTimer.instance;
    var expired = 0;
    timer.onExpire = () async => expired++;
    timer.start(const Duration(seconds: 30)); // already in its last minute
    expect(timer.warning.value, isTrue);
    SleepTimerPrompt.show(navigator.currentState!);
    await tester.pumpAndSettle();
    expect(find.text('Still watching?'), findsOneWidget);
    // OK on the focused line = Keep watching.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Still watching?'), findsNothing);
    expect(timer.minutesLeft.value, 30);
    expect(expired, 0);
    timer.cancel();
  });

  testWidgets('Still watching?: no answer = it closes and playback stops',
      (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        navigatorKey: navigator,
        theme: ThemeData.dark(),
        home: const Scaffold(body: SizedBox())));
    final timer = SleepTimer.instance;
    var expired = 0;
    timer.onExpire = () async => expired++;
    timer.start(const Duration(seconds: 20));
    SleepTimerPrompt.show(navigator.currentState!);
    await tester.pumpAndSettle();
    expect(find.text('Still watching?'), findsOneWidget);
    await tester.pump(const Duration(seconds: 21));
    await tester.pumpAndSettle();
    expect(find.text('Still watching?'), findsNothing);
    expect(expired, 1);
    expect(timer.on, isFalse);
  });

  testWidgets('Still watching?: Stop now stops at once', (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        navigatorKey: navigator,
        theme: ThemeData.dark(),
        home: const Scaffold(body: SizedBox())));
    final timer = SleepTimer.instance;
    var expired = 0;
    timer.onExpire = () async => expired++;
    timer.start(const Duration(seconds: 50));
    SleepTimerPrompt.show(navigator.currentState!);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stop now'));
    await tester.pumpAndSettle();
    expect(expired, 1);
    expect(timer.on, isFalse);
  });
}
