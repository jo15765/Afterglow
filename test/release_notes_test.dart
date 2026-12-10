
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/settings/release_notes_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/app_update_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/mode_button.dart';
import 'package:nox_iptv/widgets/release_notes_view.dart';
import 'package:nox_iptv/widgets/update_prompt.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Discord suggestion "Scrollable change log on update available view"
/// (owner's photo of test build 1170, 2026-12-04): the popup showed five
/// bullets cut to two lines, the last one under the buttons. Now the whole
/// notes scroll in a box the remote reaches, and Settings has a Release notes
/// page ("a change log page within settings would be nice").
const _testBuildNotes = '''## What to test

1. **External player (VLC, MX Player, Just Player)** - Android with one of those apps installed.
   **Try:** Settings > Playback > Player > Player app: pick it.
   **Check:** it plays in that app.

**How to send feedback:** right after the problem, Settings > Help > Send log.

## Changes since test build 1140
- **External player:** VLC, MX Player or Just Player for live TV.
  - nested detail
- **Search:** Grid view per category; Up from a card row reaches the Row / List / Grid switch.

---
Settings > Check for Updates > Update channel: Test builds. See [the site](https://vespertv.app).
''';

String _longNotes() => [
      '## Changes since test build 1140',
      for (var i = 1; i <= 40; i++)
        '- **Item $i:** a change that needs a line.',
      '- **Last item:** the end of the notes.',
    ].join('\n');

Future<AppPreferences> _prefs(WidgetTester tester, {bool tv = true}) async {
  SharedPreferences.setMockInitialValues({});
  final storage = StorageService();
  await storage.init();
  final prefs = AppPreferences(storage);
  await prefs.init();
  prefs.isTelevision = tv;
  addTearDown(prefs.dispose);
  PackageInfo.setMockInitialValues(
      appName: 'VesperTV',
      packageName: 'com.nox.nox_iptv',
      version: '1.0.74',
      buildNumber: '1090',
      buildSignature: '');
  return prefs;
}

Future<void> _openPrompt(WidgetTester tester, String notes) async {
  tester.view.physicalSize = const Size(1280, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final prefs = await _prefs(tester);
  await tester.pumpWidget(MultiProvider(
    providers: [
      Provider<StorageService>.value(value: prefs.storage),
      ChangeNotifierProvider.value(value: prefs),
    ],
    child: MaterialApp(
      theme: ThemeData.dark(),
      home: Builder(
          builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                      onPressed: () => UpdatePromptDialog.show(
                          context,
                          UpdateInfo(
                              version: '1.0.75-dev.1170',
                              releaseNotes: notes,
                              downloadUrl: 'https://example.com/a.apk',
                              apkSizeBytes: 1,
                              testBuild: true)),
                      child: const Text('open')),
                ),
              )),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Future<void> _key(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pump();
}

FocusNode? get _primary => FocusManager.instance.primaryFocus;

ScrollingNotesState _notes(WidgetTester tester) =>
    tester.state<ScrollingNotesState>(find.byType(ScrollingNotes));

void main() {
  test('release notes: headings, numbered items, bullets, links gone', () {
    final blocks = ReleaseNotesText.parse(_testBuildNotes);
    String show(NoteBlock b) =>
        '${b.kind.name}${b.indent}${b.marker}:${b.text}';
    expect(blocks.map(show), [
      'heading0:What to test',
      'gap0:',
      'numbered01.:**External player (VLC, MX Player, Just Player)** - '
          'Android with one of those apps installed.',
      'text1:**Try:** Settings > Playback > Player > Player app: pick it.',
      'text1:**Check:** it plays in that app.',
      'gap0:',
      'text0:**How to send feedback:** right after the problem, Settings > '
          'Help > Send log.',
      'gap0:',
      'heading0:Changes since test build 1140',
      'bullet0:**External player:** VLC, MX Player or Just Player for live TV.',
      'bullet1:nested detail',
      'bullet0:**Search:** Grid view per category; Up from a card row '
          'reaches the Row / List / Grid switch.',
      'gap0:',
      'text0:Settings > Check for Updates > Update channel: Test builds. See '
          'the site.',
    ]);
    // The 1.0.72 notes the old plain-text helper was tested with.
    expect(
        ReleaseNotesText.parse('## VesperTV 1.0.72 (beta)\r\n\r\n'
                'Android TV and **Windows** - build 928.\r\n\r\n\r\n'
                '### Sync\r\n'
                '- **Fixed:** a `bug` in [the docs](https://vespertv.app).\r\n')
            .map(show),
        [
          'heading0:VesperTV 1.0.72 (beta)',
          'gap0:',
          'text0:Android TV and **Windows** - build 928.',
          'gap0:',
          'heading0:Sync',
          'bullet0:**Fixed:** a bug in the docs.',
        ]);
    final spans = ReleaseNotesText.spans(
        '**Try:** it and **Check:** that', const TextStyle());
    expect(spans.map((s) => '${s.style != null}:${s.text}'),
        ['true:Try:', 'false: it and ', 'true:Check:', 'false: that']);
  });

  testWidgets(
      'update popup: long notes scroll with the remote, Down past the end '
      'is back on Update', (tester) async {
    await _openPrompt(tester, _longNotes());
    expect(tester.takeException(), isNull, reason: 'nothing overflows');
    final update = find.widgetWithText(ModeButton, 'Update');
    expect(Focus.of(tester.element(find.text('Update'))).hasFocus, isTrue,
        reason: 'Update keeps the first focus');
    // The three buttons on one line (stacked, they took the notes' room).
    final ys = {
      for (final t in ['Skip this version', 'Later', 'Update'])
        tester.getCenter(find.widgetWithText(ModeButton, t)).dy.round()
    };
    expect(ys, hasLength(1));
    // The notes overflow: the box shows its scrollbar, the TV hint says Up.
    expect(_notes(tester).overflows, isTrue);
    expect(find.text('Up: read all the notes'), findsOneWidget);
    final box = tester.getRect(find.byType(ScrollingNotes));
    expect(box.bottom, lessThanOrEqualTo(tester.getRect(update).top),
        reason: 'the notes stay above the buttons');
    expect(tester.getRect(find.textContaining('Last item')).top,
        greaterThan(box.bottom),
        reason: 'the end of the notes is out of sight at first');

    // Up from Update: the notes.
    await _key(tester, LogicalKeyboardKey.arrowUp);
    expect(_primary?.debugLabel, 'update-notes');
    expect(
        tester
            .widget<Visibility>(find.ancestor(
                of: find.text('Up: read all the notes'),
                matching: find.byType(Visibility)))
            .visible,
        isFalse);
    expect(tester.getRect(find.byType(ScrollingNotes)), box,
        reason: "the box doesn't jump");
    final controller = _notes(tester).controller;
    expect(controller.offset, 0);
    // Up at the top stays.
    await _key(tester, LogicalKeyboardKey.arrowUp);
    expect(_primary?.debugLabel, 'update-notes');
    // Down scrolls (a jump of a good part of the box).
    await _key(tester, LogicalKeyboardKey.arrowDown);
    expect(controller.offset, greaterThan(40));
    for (var i = 0;
        i < 40 && controller.offset < controller.position.maxScrollExtent;
        i++) {
      await _key(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(controller.offset, controller.position.maxScrollExtent);
    final last = tester.getRect(find.textContaining('Last item'));
    expect(last.bottom, lessThanOrEqualTo(box.bottom + 1),
        reason: 'the last note can be read');
    expect(_primary?.debugLabel, 'update-notes');
    // Past the end: back on Update.
    await _key(tester, LogicalKeyboardKey.arrowDown);
    expect(_primary?.debugLabel, 'update-prompt');
    expect(tester.takeException(), isNull);
  });

  testWidgets('update popup: short notes are no stop for the remote',
      (tester) async {
    await _openPrompt(tester, '- **Search:** Grid view per category.');
    expect(_notes(tester).overflows, isFalse);
    expect(find.text('Up: read all the notes'), findsNothing);
    expect(find.textContaining('Grid view per category'), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.arrowUp);
    expect(_primary?.debugLabel, isNot('update-notes'));
  });

  test('release history: test builds on the test channel only, by version', () {
    Map<String, dynamic> r(String tag,
            {bool pre = false, bool draft = false}) =>
        {
          'tag_name': tag,
          'prerelease': pre,
          'draft': draft,
          'body': 'notes of $tag',
          'published_at': '2026-11-30T03:04:19Z',
        };
    final list = [
      r('1.0.75-dev.1170', pre: true),
      r('1.0.74'),
      r('1.0.76', draft: true),
      r('1.0.72'), // renamed in place: lower in GitHub's list
      r('1.0.73'),
    ];
    expect(
        AppUpdateService.releaseNotesFrom(list, UpdateChannel.stable)
            .map((n) => n.version),
        ['1.0.74', '1.0.73', '1.0.72']);
    final test =
        AppUpdateService.releaseNotesFrom(list, UpdateChannel.test).toList();
    expect(test.map((n) => n.version),
        ['1.0.75-dev.1170', '1.0.74', '1.0.73', '1.0.72']);
    expect(test.first.testBuild, isTrue);
    expect(test.first.notes, 'notes of 1.0.75-dev.1170');
    expect(test.first.published, isNotNull);
    expect(AppUpdateService.sameVersion('v1.0.74', '1.0.74'), isTrue);
  });

  testWidgets('Settings > Release notes: the versions, then one release',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = await _prefs(tester);
    await prefs.storage.setUpdateChannel('test');
    final service = _History([
      ReleaseNote(
          version: '1.0.75-dev.1170', notes: _longNotes(), testBuild: true),
      const ReleaseNote(version: '1.0.74', notes: '- **Pause:** live TV.'),
    ]);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: prefs.storage),
          ChangeNotifierProvider.value(value: prefs),
        ],
        child: MaterialApp(
            theme: ThemeData.dark(),
            home: ReleaseNotesScreen(updateService: service))));
    await tester.pumpAndSettle();
    expect(service.asked, [UpdateChannel.test],
        reason: "Check for Updates' channel");
    expect(find.text('Test build 1.0.75-dev.1170'), findsOneWidget);
    expect(find.text('Version 1.0.74'), findsOneWidget);
    expect(find.textContaining('Installed'), findsOneWidget,
        reason: 'the version on this device');

    await _key(tester, LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.textContaining('Item 1:'), findsOneWidget);
    final controller = _notes(tester).controller;
    expect(controller.position.maxScrollExtent, greaterThan(0));
    await _key(tester, LogicalKeyboardKey.arrowDown);
    expect(controller.offset, greaterThan(0),
        reason: 'the page takes the remote at once');
    expect(tester.takeException(), isNull);
  });
}

class _History extends AppUpdateService {
  _History(this.notes);
  final List<ReleaseNote> notes;
  final asked = <UpdateChannel>[];

  @override
  Future<List<ReleaseNote>> releaseHistory(
      {UpdateChannel channel = UpdateChannel.stable}) async {
    asked.add(channel);
    return notes;
  }
}
