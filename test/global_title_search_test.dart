import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/screens/search_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/poster_card.dart';
import 'package:nox_iptv/widgets/search_list_tiles.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Playlists extends PlaylistManager {
  _Playlists(super.storage, super.catalogDb, {this.perRow = 1});
  final int perRow;
  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      [
        for (var i = 1; i <= perRow; i++)
          Channel(
              id: '$category$i',
              rawId: '$category$i',
              playlistId: 'p',
              name: perRow == 1
                  ? 'Spider-Man $category'
                  : 'Spider-Man $category $i',
              group: category,
              url: 'https://example.test/video')
      ];
}

void main() {
  testWidgets(
      'global search uses broad title matching for live, M3U movies and M3U shows',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    // Written for the card rows; Live TV opens as a list since 2026-12-02.
    await storage.setSearchViews({'live': 'row'});
    final prefs = AppPreferences(storage);
    await prefs.init();
    final playlists = _Playlists(storage, CatalogDatabase());
    final hub = ArchiveService(storage);
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlists),
          ChangeNotifierProvider<ArchiveService>.value(value: hub),
        ],
        child: MaterialApp(
            theme: ThemeData.dark(),
            home: const SearchScreen(initialScope: 'all'))));
    await tester.enterText(find.byType(TextField), 'spiderman');
    // Results follow the text once typing pauses.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(
        tester
            .widgetList<PosterCard>(find.byType(PosterCard))
            .map((p) => p.title),
        ['Spider-Man tv', 'Spider-Man vod', 'Spider-Man series']);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    playlists.dispose();
    hub.dispose();
    prefs.dispose();
  });

  // Owner, Apple TV 1116: "Going to the end of one row brings the focus to
  // the next row but it get stuck".
  testWidgets('Left / Right stay in their row at its ends', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    // Written for the card rows; Live TV opens as a list since 2026-12-02.
    await storage.setSearchViews({'live': 'row'});
    final prefs = AppPreferences(storage);
    await prefs.init();
    final playlists = _Playlists(storage, CatalogDatabase(), perRow: 3);
    final hub = ArchiveService(storage);
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlists),
          ChangeNotifierProvider<ArchiveService>.value(value: hub),
        ],
        child: MaterialApp(
            theme: ThemeData.dark(),
            home: const SearchScreen(initialScope: 'all'))));
    await tester.enterText(find.byType(TextField), 'spiderman');
    // Results follow the text once typing pauses.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    String focusedTitle() {
      final ctx = FocusManager.instance.primaryFocus!.context!;
      return ctx.findAncestorWidgetOfExactType<PosterCard>()?.title ??
          (ctx.widget is PosterCard ? (ctx.widget as PosterCard).title : '?');
    }

    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    // Into the first row, then along it.
    await press(LogicalKeyboardKey.arrowDown);
    expect(focusedTitle(), 'Spider-Man tv 1');
    // Left at the start: the heading's Row / List switch; Down comes back.
    await press(LogicalKeyboardKey.arrowLeft);
    expect(
        FocusManager.instance.primaryFocus!.context!
            .findAncestorWidgetOfExactType<SearchViewSwitch>(),
        isNotNull);
    await press(LogicalKeyboardKey.arrowDown);
    expect(focusedTitle(), 'Spider-Man tv 1', reason: 'start of the row');
    await press(LogicalKeyboardKey.arrowRight);
    await press(LogicalKeyboardKey.arrowRight);
    expect(focusedTitle(), 'Spider-Man tv 3');
    await press(LogicalKeyboardKey.arrowRight);
    expect(focusedTitle(), 'Spider-Man tv 3',
        reason: 'end of the row: stays, never another row');
    await press(LogicalKeyboardKey.arrowLeft);
    expect(focusedTitle(), 'Spider-Man tv 2');
    // Down still changes rows.
    await press(LogicalKeyboardKey.arrowDown);
    expect(focusedTitle(), startsWith('Spider-Man vod'));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    playlists.dispose();
    hub.dispose();
    prefs.dispose();
  });
}
