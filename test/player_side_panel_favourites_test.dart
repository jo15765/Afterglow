
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/player_side_panel.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'native_live_zap_test.dart' show ZapStorage, ZapPlaylist;

Channel _ch(String id, {String playlistId = 'p'}) => Channel(
    id: '$playlistId::$id',
    rawId: id,
    playlistId: playlistId,
    name: id.toUpperCase(),
    group: 'Sports',
    isFavorite: true,
    url: 'https://example.com/$id');

/// The TV tab's Favourites group, as the side drawer reads it.
class _FavouritesPlaylist extends ZapPlaylist {
  _FavouritesPlaylist(super.storage, this.favourites);
  final List<Channel> favourites;

  @override
  List<Channel> get favoriteLiveChannelsWithGroups => List.of(favourites);

  @override
  String playlistNameFor(String playlistId) =>
      playlistId == 'q' ? 'Second list' : 'First list';
}

/// The player's side drawer, Favourites tab (Thefibertek, Discord
/// 2026-12-05: "Press the right button and it open Favorites group"; owner:
/// "a favorites drawer that would open on a live stream so a user can
/// quickly navigate their favorites list"): the TV tab's favourites with
/// what's on, the playing one tagged; OK plays.
void main() {
  Future<void> open(WidgetTester tester,
      {required List<Channel> favourites,
      required Channel playing,
      bool startOnFavourites = true,
      bool keepOpen = false,
      required Future<void> Function(
              List<String> played, ValueNotifier<int> closed)
          check}) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final storage = ZapStorage();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    prefs.panelKeepOpen = keepOpen;
    final playlist = _FavouritesPlaylist(storage, favourites);
    final playback = PlaybackService(storage, playlist);
    await playback.recordWatched(_ch('recent'));
    final epg = EpgService(storage);
    final current = ValueNotifier(playing);
    final closed = ValueNotifier(0);
    final played = <String>[];
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider<PlaybackService>.value(value: playback),
          ChangeNotifierProvider<EpgService>.value(value: epg),
        ],
        child: MaterialApp(
            home: Scaffold(
                body: ValueListenableBuilder<Channel>(
          valueListenable: current,
          builder: (context, channel, _) => SizedBox(
            width: PlayerSidePanel.width,
            child: PlayerSidePanel(
              current: channel,
              startOnFavourites: startOnFavourites,
              onClose: () => closed.value++,
              onPlay: (c) async {
                played.add(c.rawId);
                current.value = c;
              },
            ),
          ),
        )))));
    await tester.pumpAndSettle();
    await check(played, closed);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    playback.dispose();
    playlist.dispose();
    epg.dispose();
    prefs.dispose();
    await tester.pump();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  /// The row drawn highlighted (its border in the accent colour).
  String? highlighted(WidgetTester tester) {
    for (final element in find
        .descendant(
            of: find.byType(PlayerSidePanel), matching: find.byType(Container))
        .evaluate()) {
      final decoration = (element.widget as Container).decoration;
      if (decoration is! BoxDecoration) continue;
      final border = decoration.border;
      if (border is! Border || border.top.color == Colors.transparent) {
        continue;
      }
      if (decoration.borderRadius != BorderRadius.circular(8)) continue;
      // The first line: the channel's name (a Text.rich).
      return find
          .descendant(
              of: find.byElementPredicate((e) => e == element),
              matching: find.byType(Text))
          .evaluate()
          .map((e) => (e.widget as Text).textSpan?.toPlainText())
          .nonNulls
          .firstOrNull;
    }
    return null;
  }

  testWidgets(
      'opens on Favourites at the playing channel; Down + OK plays the next',
      (tester) async {
    await open(tester,
        favourites: [_ch('a'), _ch('b'), _ch('c')],
        playing: _ch('b'), check: (played, closed) async {
      expect(find.text('A'), findsOneWidget);
      expect(find.text('C'), findsOneWidget);
      expect(find.text('WATCHING'), findsOneWidget);
      expect(highlighted(tester), 'B',
          reason: 'the highlight starts on the playing channel');
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(highlighted(tester), 'C');
      await press(tester, LogicalKeyboardKey.enter);
      expect(played, ['c']);
      expect(closed.value, 1);
    });
  });

  testWidgets('OK on the playing channel just closes the drawer',
      (tester) async {
    await open(tester, favourites: [_ch('a'), _ch('b')], playing: _ch('a'),
        check: (played, closed) async {
      await press(tester, LogicalKeyboardKey.enter);
      expect(played, isEmpty);
      expect(closed.value, 1);
    });
  });

  testWidgets('a channel that is not a favourite starts on the first row',
      (tester) async {
    await open(tester, favourites: [_ch('a'), _ch('b')], playing: _ch('z'),
        check: (played, closed) async {
      expect(find.text('WATCHING'), findsNothing);
      await press(tester, LogicalKeyboardKey.enter);
      expect(played, ['a']);
    });
  });

  testWidgets('favourites from two playlists say which', (tester) async {
    await open(tester,
        favourites: [_ch('a'), _ch('b', playlistId: 'q')],
        playing: _ch('z'), check: (played, closed) async {
      expect(find.text('First list'), findsOneWidget);
      expect(find.text('Second list'), findsOneWidget);
    });
  });

  testWidgets('no favourites: says so', (tester) async {
    await open(tester, favourites: const [], playing: _ch('z'),
        check: (played, closed) async {
      expect(find.text('No favourites yet.'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.enter);
      expect(played, isEmpty);
      expect(closed.value, 0);
    });
  });

  testWidgets('Keep open: OK switches and the rows stay', (tester) async {
    await open(tester,
        keepOpen: true,
        favourites: [_ch('a'), _ch('b'), _ch('c')],
        playing: _ch('a'), check: (played, closed) async {
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.enter);
      expect(played, ['b']);
      expect(closed.value, 0);
      expect(highlighted(tester), 'B');
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.enter);
      expect(played, ['b', 'c']);
      // OK on what's playing now: done.
      await press(tester, LogicalKeyboardKey.enter);
      expect(closed.value, 1);
    });
  });

  testWidgets('Left / Right reach the other tabs, Favourites keeps its row',
      (tester) async {
    await open(tester,
        favourites: [_ch('a'), _ch('b'), _ch('c')],
        playing: _ch('c'), check: (played, closed) async {
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(find.text('RECENT'), findsOneWidget, reason: 'Last channels');
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(highlighted(tester), 'C');
      await press(tester, LogicalKeyboardKey.enter);
      expect(played, isEmpty, reason: 'C is playing');
      expect(closed.value, 1);
    });
  });

  // A drawer opened on Favourites isn't the tab Left's drawer reopens on.
  testWidgets('Left\'s own drawer still opens on Last channels afterwards',
      (tester) async {
    await open(tester, favourites: [_ch('a')], playing: _ch('z'),
        check: (played, closed) async {
      // My Teams, then back: a normal drawer would remember it.
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(find.text('A'), findsNothing);
    });
    await open(tester,
        startOnFavourites: false,
        favourites: [_ch('a')],
        playing: _ch('z'), check: (played, closed) async {
      expect(find.text('RECENT'), findsOneWidget);
      // Its Right reaches Favourites as well.
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(find.text('A'), findsOneWidget);
      // Back to Last channels, so the next test's drawer starts there.
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(find.text('RECENT'), findsOneWidget);
    });
  });
}
