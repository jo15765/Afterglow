import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/music/music_screen.dart';
import 'package:nox_iptv/screens/music/music_search.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/music/music_library.dart';
import 'package:nox_iptv/services/music/music_models.dart';
import 'package:nox_iptv/services/music/music_player.dart';
import 'package:nox_iptv/services/music/ytm_client.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// V-Musik with a TV remote (owner, 2026-12-05): rows stop at their ends
/// (Right past an album row's end went on into the Songs grid and moved its
/// place), the mini player is a small pill that opens with the remote on
/// it, and holding Down / Up goes to it / to the tabs.
void main() {
  Future<AppPreferences> setUpApp({String? queue}) async {
    SharedPreferences.setMockInitialValues(
        {if (queue != null) 'vesper_music_queue': queue});
    final storage = StorageService();
    await storage.init();
    MusicLibrary.instance = MusicLibrary(storage);
    MusicPlayer.storageHook = storage;
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    return prefs;
  }

  tearDown(() {
    MusicLibrary.instance = null;
    MusicPlayer.storageHook = null;
    MusicPlayer.instance.debugReset();
  });

  String? focused() => FocusManager.instance.primaryFocus?.debugLabel;

  Future<void> key(WidgetTester tester, LogicalKeyboardKey k) async {
    await tester.sendKeyEvent(k);
    await tester.pump();
    await tester.pump();
  }

  testWidgets('search rows stop at their ends; Up finds the Songs where left',
      (tester) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = await setUpApp();
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: prefs,
      child: MaterialApp(
        home: Scaffold(
          body: MusicSearchTab(
              tv: true, ytm: _FakeYtm(), initialQuery: 'old number sev'),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(focused(), 'music-filters-0', reason: 'a search lands on its chips');

    // Only the videos that share the words typed.
    expect(find.text('The Trespassers - Old Number Seven'), findsOneWidget);
    expect(find.text('Bass Hit'), findsNothing);
    expect(find.text('Lesbian Love'), findsNothing);

    await key(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'music-songs-0');
    for (var i = 0; i < 3; i++) {
      await key(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(focused(), 'music-songs-3', reason: 'down its first column');
    await key(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'music-albums-0');
    for (var i = 0; i < 6; i++) {
      await key(tester, LogicalKeyboardKey.arrowRight);
    }
    expect(focused(), 'music-albums-2', reason: "the row's end keeps it");
    await key(tester, LogicalKeyboardKey.arrowUp);
    expect(focused(), 'music-songs-3', reason: 'the Songs where it left them');
    await key(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'music-albums-2');
    for (var i = 0; i < 4; i++) {
      await key(tester, LogicalKeyboardKey.arrowLeft);
    }
    expect(focused(), 'music-albums-0', reason: 'the start keeps it too');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('TV mini player: a pill; Down held opens it, Up held = tabs',
      (tester) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = await setUpApp(
        queue: jsonEncode({
      'songs': [
        const MusicTrack(
            videoId: 'v1',
            title: 'Be By You',
            artists: [MusicArtistRef('Luke Combs')]).toJson()
      ],
      'index': 0,
      'positionMs': 0,
    }));
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: prefs,
      child: const MaterialApp(home: MusicScreen(initialTab: MusicTab.library)),
    ));
    await tester.pump(const Duration(seconds: 1));
    expect(focused(), 'top-pill-music-library');
    expect(find.text('Be By You'), findsOneWidget);
    Size pill() => tester.getSize(find.descendant(
        of: find.byType(MusicTvMiniBar),
        matching: find.byType(AnimatedContainer)));
    expect(pill().width, 400, reason: 'a small pill, not the whole width');
    expect(find.byTooltip('Previous'), findsNothing);

    // Down held: the first press moves as usual, two seconds in the remote
    // is on the player, which opens into the bar.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(focused(), 'music-chips-0');
    await tester.pump(const Duration(milliseconds: 2100));
    expect(focused(), 'music-mini-tile');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 400));
    expect(pill().width, 860);
    expect(find.byTooltip('Previous'), findsOneWidget);
    expect(focused(), 'music-mini-tile', reason: 'the release changed nothing');

    // Up: back where it was; the bar closes into the pill.
    await key(tester, LogicalKeyboardKey.arrowUp);
    expect(focused(), 'music-chips-0');
    await tester.pump(const Duration(milliseconds: 400));
    expect(pill().width, 400);

    // Up held from further down: the tabs.
    await key(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), isNot('music-chips-0'));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2100));
    expect(focused(), 'top-pill-music-library');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(focused(), 'top-pill-music-library');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}

class _FakeYtm extends YtmClient {
  _FakeYtm() : super(country: () => 'US', signIn: () => null);

  static final _songs = [
    for (var i = 0; i < 8; i++)
      MusicTrack(
          videoId: 's$i',
          title: 'Song $i',
          artists: const [MusicArtistRef('The Devil Makes Three')]),
  ];

  @override
  Future<MusicSearchResults> search(String query) async => MusicSearchResults(
        songs: _songs,
        albums: [
          for (var i = 0; i < 3; i++)
            MusicCollection(
                id: 'MPRE$i',
                kind: MusicCollectionKind.album,
                title: 'Album $i'),
        ],
        artists: const [
          MusicCollection(
              id: 'UC1', kind: MusicCollectionKind.artist, title: 'Artist'),
        ],
        videos: const [
          MusicTrack(
              videoId: 'v1',
              title: 'The Trespassers - Old Number Seven',
              artists: [MusicArtistRef('webvideoremote')],
              isVideo: true),
          MusicTrack(
              videoId: 'v2',
              title: 'Bass Hit',
              artists: [MusicArtistRef('Kochief')],
              isVideo: true),
          MusicTrack(
              videoId: 'v3',
              title: 'Lesbian Love',
              artists: [MusicArtistRef('Alex Angel')],
              isVideo: true),
        ],
      );

  @override
  Future<List<MusicTrack>> searchSongs(String query) async => _songs;
}
