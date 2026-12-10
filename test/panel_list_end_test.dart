
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/settings/addons_screen.dart';
import 'package:nox_iptv/screens/settings/dispatcharr_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/device_memory_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/reveal_on_screen.dart';
import 'package:nox_iptv/widgets/settings_scaffold.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Text under a list's last control (it can't take focus) scrolls into view
/// when the remote reaches that control: on a TV the last line of
/// Dispatcharr's and Online subtitles' notes stayed cut at the floating
/// panel's edge (owner, 2026-12-05).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  void expectInside(Rect inner, Rect outer, String what) {
    expect(
      inner.top >= outer.top - 0.5 && inner.bottom <= outer.bottom + 0.5,
      isTrue,
      reason: '$what $inner is cut by its scrolling area $outer',
    );
  }

  Future<void> down(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
  }

  group('RevealListEnd', () {
    late FocusNode first, last;

    Future<void> pumpList(WidgetTester tester, {required bool controlAtEnd}) {
      first = FocusNode();
      last = FocusNode();
      addTearDown(first.dispose);
      addTearDown(last.dispose);
      return tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              height: 300,
              child: RevealListEnd(
                child: ListView(children: [
                  TextButton(
                      focusNode: first,
                      autofocus: true,
                      onPressed: () {},
                      child: const Text('First')),
                  const SizedBox(height: 200),
                  TextButton(
                      focusNode: last,
                      onPressed: () {},
                      child: const Text('Last')),
                  const SizedBox(key: Key('note'), height: 60),
                  if (controlAtEnd)
                    TextButton(onPressed: () {}, child: const Text('After')),
                ]),
              ),
            ),
          ),
        ),
      ));
    }

    testWidgets('the last control brings up what is under it', (tester) async {
      await pumpList(tester, controlAtEnd: false);
      await tester.pumpAndSettle();
      final list = tester.getRect(find.byType(ListView));
      expect(tester.getRect(find.byKey(const Key('note'))).bottom,
          greaterThan(list.bottom),
          reason: 'the note starts below the edge');
      await down(tester);
      expect(last.hasPrimaryFocus, isTrue);
      expectInside(
          tester.getRect(find.byKey(const Key('note'))), list, 'the note');
      expectInside(tester.getRect(find.text('Last')), list, 'the control');
    });

    testWidgets('a control further down: only that control is shown',
        (tester) async {
      await pumpList(tester, controlAtEnd: true);
      await tester.pumpAndSettle();
      final list = tester.getRect(find.byType(ListView));
      await down(tester);
      expect(last.hasPrimaryFocus, isTrue);
      final position =
          tester.state<ScrollableState>(find.byType(Scrollable).first).position;
      expect(position.pixels, lessThan(position.maxScrollExtent),
          reason: 'Down goes on to the next control, which reveals itself');
      expectInside(tester.getRect(find.text('Last')), list, 'the control');
    });
  });

  group('floating Settings panels on a TV', () {
    Future<void> pumpPanel(WidgetTester tester, Widget page) async {
      DeviceTypeService.television = true;
      addTearDown(() => DeviceTypeService.television = false);
      // A 1080p TV box: 960 x 540 logical pixels.
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService();
      await storage.init();
      final prefs = AppPreferences(storage)..isTelevision = true;
      await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
        ],
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(body: SettingsFloating(child: page)),
        ),
      ));
      await tester.pumpAndSettle();
    }

    Rect panelList(WidgetTester tester) => tester.getRect(find
        .descendant(
            of: find.byType(SettingsScaffold),
            matching: find.byType(Scrollable))
        .first);

    Future<void> downTo(WidgetTester tester, Finder control) async {
      for (var i = 0; i < 8; i++) {
        final button = tester.widget<ButtonStyleButton>(control);
        if (button.focusNode?.hasPrimaryFocus ?? false) return;
        await down(tester);
      }
      fail('the remote never reached $control');
    }

    testWidgets('Dispatcharr: the note under Connect shows', (tester) async {
      await pumpPanel(tester, const DispatcharrScreen());
      final connect = find.ancestor(
          of: find.text('Connect'),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton));
      await downTo(tester, connect);
      expectInside(
          tester.getRect(find.textContaining('Your password is only sent')),
          panelList(tester),
          'the password note');
      expectInside(tester.getRect(connect), panelList(tester), 'Connect');
    });

    testWidgets('Online subtitles: the note under Add shows', (tester) async {
      await pumpPanel(tester, const AddonsScreen());
      final add = find.ancestor(
          of: find.text('Add'),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton));
      await downTo(tester, add);
      expectInside(
          tester.getRect(find.textContaining('Only subtitle add-ons work')),
          panelList(tester),
          'the add-on note');
      expectInside(tester.getRect(add), panelList(tester), 'Add');
    });
  });
}
