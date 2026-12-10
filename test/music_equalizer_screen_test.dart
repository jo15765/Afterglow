import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/music/music_equalizer_screen.dart';
import 'package:nox_iptv/screens/music/music_output_picker.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/music/music_sound.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Target implements MusicSoundTarget {
  final calls = <String>[];
  List<MusicOutput> list = const [];
  final changes = StreamController<List<MusicOutput>>.broadcast(sync: true);

  @override
  Future<void> setEqualizer(
          {required bool on,
          required List<double> bands,
          required double preamp}) async =>
      calls.add('eq $on');

  @override
  Future<void> setOutput(String? id) async => calls.add('output $id');

  @override
  Future<List<MusicOutput>?> outputs() async => list;

  @override
  Future<void> watchOutputs(bool on) async => calls.add('watch $on');

  @override
  Stream<List<MusicOutput>> get outputsChanged => changes.stream;
}

/// V-Musik settings > Sound > Equalizer and Output (owner, 2026-12-05):
/// the page works with a TV remote (Left / Right band to band, Up / Down
/// move a band, OK on chips, hold OK deletes the viewer's preset, Back
/// leaves) and with touch (drag a band, Save as preset, ✕).
void main() {
  late MusicSound sound;
  late _Target target;
  late AppPreferences prefs;
  final nav = GlobalKey<NavigatorState>();

  Future<void> setUpApp({bool tv = false}) async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = tv;
    target = _Target();
    sound = MusicSound(
        storage: () => storage,
        target: () => target,
        supported: () => true,
        saveDelay: Duration.zero);
  }

  /// A home page with the equalizer pushed over it (Back has somewhere to go).
  Future<void> show(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: prefs,
      child: MaterialApp(
        navigatorKey: nav,
        home: const Scaffold(body: Text('home')),
      ),
    ));
    unawaited(nav.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => MusicEqualizerScreen(sound: sound))));
    await tester.pumpAndSettle();
  }

  String? focused() => FocusManager.instance.primaryFocus?.debugLabel;

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key,
      {int times = 1}) async {
    for (var i = 0; i < times; i++) {
      await tester.sendKeyEvent(key);
      await tester.pump();
    }
  }

  testWidgets('a TV remote: bands, preamp, presets, Reset, Back',
      (tester) async {
    await setUpApp(tv: true);
    await show(tester, const Size(960, 540));
    expect(focused(), 'eq-switch', reason: 'the remote starts on the switch');
    expect(find.text('Turned off'), findsOneWidget);

    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focused(), 'eq-band-31', reason: 'Left: to the bands');
    await press(tester, LogicalKeyboardKey.arrowUp, times: 3);
    expect(sound.bands[0], 1.5, reason: 'Up: half a dB a press');
    expect(sound.eqOn, isTrue, reason: 'moving a band turns it on');
    expect(find.text('Custom'), findsOneWidget);
    expect(find.text('+1.5'), findsOneWidget, reason: 'the value above it');

    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focused(), 'eq-band-62');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(sound.bands[1], -0.5);

    await press(tester, LogicalKeyboardKey.arrowLeft, times: 2);
    expect(focused(), 'eq-preamp');
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focused(), 'eq-preamp', reason: 'the first slider keeps the remote');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(sound.preamp, 0.5);

    await press(tester, LogicalKeyboardKey.arrowRight, times: 10);
    expect(focused(), 'eq-band-16000');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focused(), 'eq-switch', reason: 'past the last band: beside it');

    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'eq-reset');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'eq-chip-flat');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focused(), 'eq-chip-bass_boost');
    await press(tester, LogicalKeyboardKey.select);
    expect(sound.matchingPreset?.id, 'bass_boost');
    expect(sound.bands, MusicEqPreset.builtIns[1].bands);
    expect(find.text('Bass boost'), findsNWidgets(2),
        reason: 'the chip and the switch row say it');

    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'eq-chip-treble_boost', reason: 'a column down');
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focused(), 'eq-chip-bass_reducer');
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focused(), 'eq-band-16000',
        reason: 'Left of the presets: the band the remote was last on');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focused(), 'eq-chip-bass_reducer', reason: 'and back');

    await press(tester, LogicalKeyboardKey.arrowUp, times: 2);
    expect(focused(), 'eq-reset');
    await press(tester, LogicalKeyboardKey.select);
    expect(sound.bands.every((b) => b == 0), isTrue);
    expect(sound.preamp, 0);
    expect(sound.matchingPreset?.id, 'flat');

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(MusicEqualizerScreen), findsNothing,
        reason: 'Back leaves');
    expect(find.text('home'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('a TV remote: hold OK on a saved preset deletes it',
      (tester) async {
    await setUpApp(tv: true);
    sound.setBand(0, 3);
    sound.savePreset('Mine');
    await show(tester, const Size(960, 540));
    final id = sound.savedPresets.single.id;
    expect(find.text('Mine'), findsNWidgets(2), reason: 'chip + switch row');

    // The switch, Reset, then the presets two by two: Mine is the 16th.
    await press(tester, LogicalKeyboardKey.arrowDown, times: 2);
    expect(focused(), 'eq-chip-flat');
    await press(tester, LogicalKeyboardKey.arrowDown, times: 7);
    expect(focused(), 'eq-chip-acoustic');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focused(), 'eq-chip-$id');

    // A hold: the press, the remote's repeats past HoldToActivate's time.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
    await tester.pump();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('Delete the preset Mine?'), findsOneWidget);
    await tester.tap(find.text('Delete preset'));
    await tester.pumpAndSettle();
    expect(sound.savedPresets, isEmpty);
    expect(find.text('Mine'), findsNothing);
    expect(focused(), 'eq-chip-save', reason: 'the chip now in its place');
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('touch: drag a band, save a preset, delete it with ✕',
      (tester) async {
    await setUpApp();
    await show(tester, const Size(400, 860));
    expect(find.text('Touch and drag the bands'), findsOneWidget);
    expect(focused(), isNot(startsWith('eq-')),
        reason: 'no focus ring on a phone');

    final band = find
        .byWidgetPredicate((w) => w is Semantics && w.properties.label == '1k');
    expect(band, findsOneWidget);
    await tester.drag(band, const Offset(0, -70));
    await tester.pump();
    expect(sound.bands[5], greaterThan(3));
    expect(sound.eqOn, isTrue);

    await tester.ensureVisible(find.text('Save as preset'));
    await tester.tap(find.text('Save as preset'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Gym');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(sound.savedPresets.single.name, 'Gym');
    expect(sound.matchingPreset?.name, 'Gym');
    expect(find.text('Gym'), findsNWidgets(2));

    await tester.ensureVisible(find.byTooltip('Delete preset'));
    await tester.tap(find.byTooltip('Delete preset'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete preset'));
    await tester.pumpAndSettle();
    expect(sound.savedPresets, isEmpty);
    expect(sound.eqSummary, 'Custom');
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets(
      'Output: Automatic, the outputs, the one in use; it follows '
      'devices coming and going', (tester) async {
    await setUpApp();
    const speaker =
        MusicOutput(id: 'speaker|P', kind: 'speaker', name: 'P', inUse: true);
    const buds = MusicOutput(
        id: 'bluetooth|AA:BB', kind: 'bluetooth', name: 'WH-1000XM5');
    target.list = [speaker, buds];
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: prefs,
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showMusicOutputPicker(context, sound: sound),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Automatic'), findsOneWidget);
    expect(find.text("The system's choice"), findsOneWidget);
    expect(find.text('In use now'), findsOneWidget, reason: 'the speaker');
    expect(find.text('WH-1000XM5'), findsOneWidget);
    expect(find.text('Bluetooth'), findsOneWidget);
    expect(target.calls, contains('watch true'),
        reason: 'devices are followed while it shows');

    // A USB DAC is plugged in while the list shows.
    target.changes.add([
      speaker,
      buds,
      const MusicOutput(id: 'usb|DAC', kind: 'usb', name: 'Apple USB-C'),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('Apple USB-C'), findsOneWidget);

    await tester.tap(find.text('WH-1000XM5'));
    await tester.pumpAndSettle();
    expect(find.text('Automatic'), findsNothing, reason: 'picked: it closes');
    expect(target.calls, contains('output bluetooth|AA:BB'));
    expect(sound.outputId, buds.id);
    expect(sound.outputSummary, 'WH-1000XM5');
    expect(target.calls.lastIndexOf('watch false'),
        greaterThan(target.calls.lastIndexOf('watch true')),
        reason: 'nothing shows the list any more');
    await tester.pump(const Duration(milliseconds: 50));
  });
}
