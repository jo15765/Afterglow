
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/music/music_screen.dart';
import 'package:nox_iptv/screens/music/music_search.dart';
import 'package:nox_iptv/screens/music/music_widgets.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/music/music_library.dart';
import 'package:nox_iptv/services/music/music_models.dart';
import 'package:nox_iptv/services/music/music_player.dart';
import 'package:nox_iptv/services/music/ytm_client.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// V-Musik's screen at a TV's and a phone's size, every tab, offline (tests
/// get no network: YouTube Music "doesn't answer"): no layout error, the
/// Retry message, the Library's own rows.
void main() {
  Future<AppPreferences> setUpApp({required bool tv}) async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    MusicLibrary.instance = MusicLibrary(storage);
    MusicPlayer.storageHook = storage;
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = tv;
    return prefs;
  }

  tearDown(() {
    MusicLibrary.instance = null;
    MusicPlayer.storageHook = null;
    MusicPlayer.instance.debugReset();
  });

  // Alpha 1195 review (V11): one counter for suggestions, search and
  // filter: typing while a search loaded dropped its answer and left the
  // spinner on until the next search.
  testWidgets('typing while a search loads keeps its answer', (tester) async {
    final prefs = await setUpApp(tv: false);
    final ytm = _SlowSearchYtm();
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: prefs,
      child: MaterialApp(
          home: Scaffold(body: MusicSearchTab(tv: false, ytm: ytm))),
    ));
    await tester.enterText(find.byType(TextField), 'daft');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    // More typed while it loads: words completing it are asked.
    await tester.enterText(find.byType(TextField), 'daft p');
    await tester.pump(const Duration(milliseconds: 400));
    expect(ytm.suggestionsAsked, 1);
    ytm.searchAnswer.complete(const MusicSearchResults());
    ytm.songsAnswer.complete(const <MusicTrack>[]);
    await tester.pump();
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Nothing found for "daft".'), findsOneWidget);
  });

  testWidgets('Down goes past a line of text to the next row', (tester) async {
    final rows = MusicRows();
    addTearDown(rows.dispose);
    rows.order(['a', 'note', 'b']);
    Widget tile(String key) => MusicTile(
        focusNode: rows.row(key).node(0),
        onTap: () {},
        builder: (_, __) => SizedBox(width: 100, height: 40, child: Text(key)));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MusicRowsKeys(
          rows: rows,
          child: Column(children: [
            tile('a'),
            const Text('Play a few songs...'),
            tile('b'),
          ]),
        ),
      ),
    ));
    rows.row('a').focus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(rows.row('b').hasFocus, isTrue,
        reason: 'the text line between them has nothing to land on');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(rows.row('a').hasFocus, isTrue);
  });

  testWidgets('a remote: tabs -> first row -> along it -> back up',
      (tester) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = await setUpApp(tv: true);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: prefs,
      child: const MaterialApp(home: MusicScreen(initialTab: MusicTab.library)),
    ));
    await tester.pump(const Duration(seconds: 1));
    String? focused() => FocusManager.instance.primaryFocus?.debugLabel;
    expect(focused(), 'top-pill-music-library',
        reason: 'the remote starts on the tabs, on the tab shown');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(focused(), 'music-chips-0',
        reason: 'Down: the first row (the Everything chip)');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(focused(), 'music-chips-1');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(focused(), 'top-pill-music-library',
        reason: 'Up past the first row');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(focused(), 'music-chips-1', reason: 'back where it was');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  for (final (name, size, tv) in [
    ('TV', const Size(960, 540), true),
    ('phone', const Size(390, 844), false),
  ]) {
    testWidgets('every tab on a $name', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final prefs = await setUpApp(tv: tv);
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: prefs,
        child: const MaterialApp(home: MusicScreen()),
      ));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(find.text('Retry'), findsWidgets,
          reason: 'offline: YouTube Music did not answer');

      for (final tab in ['New', 'Radio', 'Library', 'Search', 'Home']) {
        await tester.tap(find.text(tab).last);
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull, reason: tab);
        if (tab == 'Library') {
          expect(find.text('Liked songs'), findsOneWidget);
          await tester.scrollUntilVisible(find.text('Import from Spotify'), 150,
              scrollable: find.descendant(
                  of: find.byKey(const ValueKey('music-library-mine')),
                  matching: find.byType(Scrollable)));
          expect(find.text('Import from Spotify'), findsOneWidget);
        }
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  }
}

/// Search answers that wait for the test; suggestions answer at once.
class _SlowSearchYtm extends YtmClient {
  _SlowSearchYtm() : super(country: () => 'US');

  final searchAnswer = Completer<MusicSearchResults>();
  final songsAnswer = Completer<List<MusicTrack>>();
  int suggestionsAsked = 0;

  @override
  Future<MusicSearchResults> search(String query) => searchAnswer.future;

  @override
  Future<List<MusicTrack>> searchSongs(String query) => songsAnswer.future;

  @override
  Future<({List<String> words, List<Object> items})> suggestions(
      String input) async {
    suggestionsAsked++;
    return (words: const <String>[], items: const <Object>[]);
  }
}
