import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/screens/search_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/tmdb_enrichment_service.dart';
import 'package:nox_iptv/widgets/glass_filter_chip.dart';
import 'package:nox_iptv/widgets/poster_card.dart';
import 'package:nox_iptv/widgets/search_list_tiles.dart';
import 'package:nox_iptv/widgets/tv_text_field_gate.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// [live] TSN channels; [vod] movies and one show (M3U, no catalog
/// database).
class _Playlists extends PlaylistManager {
  _Playlists(super.storage, super.catalogDb,
      {this.live = 3, this.vod = 1, this.years = const [], this.vodNames});

  /// The movies' names, when a test needs its own.
  final List<String>? vodNames;
  final int live;
  final int vod;

  /// Movie names with these years ("TSN Film A (1984)"; null = none).
  final List<int?> years;

  /// With [vodNames], the same channels each time (as the real lists are).
  final _kept = <String, List<Channel>>{};

  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      vodNames == null
          ? _make(category)
          : _kept.putIfAbsent(category, () => _make(category));

  List<Channel> _make(String category) => [
        for (var i = 1;
            i <= (category == 'tv' ? live : (category == 'vod' ? vod : 1));
            i++)
          Channel(
              id: '$category$i',
              rawId: '$category$i',
              playlistId: 'p',
              name: category == 'vod' && vodNames != null
                  ? vodNames![i - 1]
                  : category == 'tv'
                      ? 'TSN $i'
                      : category == 'vod' && years.isNotEmpty
                          ? 'TSN Film ${String.fromCharCode(64 + i)}'
                              '${years[i - 1] == null ? '' : ' (${years[i - 1]})'}'
                          : (category == 'vod' && vod > 1
                              ? 'TSN Film ${i <= 26 ? String.fromCharCode(64 + i) : 'Z${String.fromCharCode(38 + i)}'}'
                              : 'TSN Story $category'),
              group: category,
              url: 'https://example.test/$category$i')
      ];
}

/// Now / next for every channel; [programmes] = the guide's answer to a
/// programme search for "tsn".
class _Epg extends EpgService {
  _Epg(super.storage, {this.programmes = false});
  final bool programmes;
  final _at = DateTime.now();

  /// Programme searches asked of the guide, and their words.
  int calls = 0;
  final asked = <String>[];

  /// Holds every answer until completed (a slow guide).
  Completer<void>? gate;

  @override
  Future<List<EpgProgram>> searchProgrammes(String query,
      {Duration ahead = const Duration(hours: 48),
      int maxTitles = 60,
      int limit = 300,
      int sieve = 1000}) async {
    calls++;
    asked.add(query);
    await gate?.future;
    return !programmes || !query.toLowerCase().contains('tsn')
        ? const []
        : [
            EpgProgram(
                channelId: 'tv1',
                title: 'TSN Hockey',
                start: _at.subtract(const Duration(minutes: 30)),
                stop: _at.add(const Duration(minutes: 30))),
            EpgProgram(
                channelId: 'tv2',
                title: 'TSN SportsCentre',
                start: _at.add(const Duration(days: 1)),
                stop: _at.add(const Duration(days: 1, hours: 1))),
            // A guide channel none of the viewer's channels show.
            EpgProgram(
                channelId: 'elsewhere',
                title: 'TSN Replay',
                start: _at.add(const Duration(hours: 2)),
                stop: _at.add(const Duration(hours: 3))),
          ];
  }

  @override
  EpgProgram? getCurrentProgram(String channelId) => EpgProgram(
      channelId: channelId,
      title: 'Hockey on $channelId',
      start: _at.subtract(const Duration(minutes: 30)),
      stop: _at.add(const Duration(minutes: 30)));
  @override
  EpgProgram? getNextProgram(String channelId) => EpgProgram(
      channelId: channelId,
      title: 'SportsCentre',
      start: _at.add(const Duration(minutes: 30)),
      stop: _at.add(const Duration(minutes: 90)));
}

/// TMDB says 1999 for everything.
class _Years extends TmdbEnrichmentService {
  _Years(super.storage, super.db);
  @override
  Future<void> enrichVod(List<Channel> items,
      {void Function(int, int)? onProgress, bool Function()? stop}) async {
    for (final c in items) {
      c.releaseDate = DateTime(1999);
    }
  }
}

void main() {
  late StorageService storage;
  late AppPreferences prefs;
  late _Playlists playlists;
  late ArchiveService hub;
  late _Epg epg;

  Future<void> pump(WidgetTester tester,
      {int live = 3,
      int vod = 1,
      Map<String, String> views = const {},
      bool tv = false,
      bool wide = false,
      bool programmes = false,
      String? text = 'tsn',
      List<int?> years = const [],
      List<String>? vodNames,
      Size size = const Size(1280, 1600)}) async {
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = tv;
    if (wide) prefs.setWideCards(true);
    await storage.setSearchViews(views);
    final catalog = CatalogDatabase();
    if (vodNames != null) await storage.setTmdbApiKey('key');
    playlists = _Playlists(storage, catalog,
        live: live,
        vod: vodNames?.length ?? (years.isNotEmpty ? years.length : vod),
        years: years,
        vodNames: vodNames);
    hub = ArchiveService(storage);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          Provider<CatalogDatabase>.value(value: catalog),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlists),
          ChangeNotifierProvider<ArchiveService>.value(value: hub),
          ChangeNotifierProvider<EpgService>.value(
              value: epg = _Epg(storage, programmes: programmes)),
        ],
        child: MaterialApp(
            theme: ThemeData.dark(),
            home: const SearchScreen(initialScope: 'all'))));
    if (text != null) {
      await tester.enterText(find.byType(TextField), text);
      // Results follow the text once typing pauses.
      await tester.pump(const Duration(milliseconds: 400));
    }
    await tester.pumpAndSettle();
  }

  Future<void> done(WidgetTester tester) async {
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    playlists.dispose();
    hub.dispose();
    prefs.dispose();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  String focused() {
    final ctx = FocusManager.instance.primaryFocus!.context!;
    if (ctx.findAncestorWidgetOfExactType<SearchViewSwitch>() != null ||
        ctx.widget is SearchViewSwitch) {
      return 'switch';
    }
    return ctx
            .findAncestorWidgetOfExactType<SearchChannelTile>()
            ?.channel
            .name ??
        ctx.findAncestorWidgetOfExactType<SearchTitleTile>()?.title ??
        ctx.findAncestorWidgetOfExactType<PosterCard>()?.title ??
        '?';
  }

  testWidgets('every category opens as a row (owner on 1140)', (tester) async {
    await pump(tester);
    expect(find.byType(SearchChannelTile), findsNothing);
    expect(find.byType(SearchTitleTile), findsNothing);
    expect(
        tester
            .widgetList<PosterCard>(find.byType(PosterCard))
            .map((p) => p.title),
        ['TSN 1', 'TSN 2', 'TSN 3', 'TSN Story vod', 'TSN Story series']);
    await done(tester);
  });

  testWidgets('channels as a guide list: now with its progress, next',
      (tester) async {
    await pump(tester, views: {'live': 'list'});
    expect(find.byType(SearchChannelTile), findsNWidgets(3));
    expect(find.text('TSN 1'), findsOneWidget);
    expect(find.textContaining('Hockey on tv1'), findsOneWidget);
    expect(find.textContaining('SportsCentre'), findsNWidgets(3));
    expect(find.byType(LinearProgressIndicator), findsNWidgets(3));
    // Movies and shows stay poster rows.
    expect(
        tester
            .widgetList<PosterCard>(find.byType(PosterCard))
            .map((p) => p.title),
        ['TSN Story vod', 'TSN Story series']);
    await done(tester);
  });

  testWidgets('each category switches between Row and List, remembered',
      (tester) async {
    await pump(tester, views: {'live': 'list'});
    // Live TV's switch (the first one): to Row.
    await tester.tap(find.byType(SearchViewSwitch).first);
    await tester.pumpAndSettle();
    expect(find.byType(SearchChannelTile), findsNothing);
    expect(storage.getSearchViews()['live'], 'row');
    // Movies' switch (the second): to Grid.
    await tester.tap(find.byType(SearchViewSwitch).at(1));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('moviesg_vod1')), findsOneWidget);
    expect(find.byType(SearchTitleTile), findsNothing);
    expect(storage.getSearchViews(), {'live': 'row', 'movies': 'list'});
    await done(tester);
  });

  testWidgets(
      'the remote: Down walks the list, Up past it = its switch, '
      'Left = the switch, OK flips it', (tester) async {
    await pump(tester, views: {'live': 'list'});
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'TSN 1');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'TSN 2');
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'TSN Story vod', reason: 'past the list: next category');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focused(), 'switch', reason: "Movies' switch first");
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focused(), 'TSN 3', reason: 'back up: the list\'s last line');
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focused(), 'switch');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'TSN 1');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focused(), 'switch');
    await press(tester, LogicalKeyboardKey.select);
    expect(find.byType(SearchChannelTile), findsNothing,
        reason: 'OK on the switch: Row');
    expect(focused(), 'switch');
    await done(tester);
  });

  testWidgets('a long list stops at 150 and says how to narrow it',
      (tester) async {
    await pump(tester, live: 400, views: {'live': 'list'});
    // The line comes after the 150th channel: scroll the page down to it.
    await tester.scrollUntilVisible(
        find.textContaining('Showing 150 of 400'), 600,
        scrollable: find
            .byWidgetPredicate(
                (w) => w is Scrollable && w.axisDirection == AxisDirection.down)
            .first);
    expect(find.textContaining('Showing 150 of 400'), findsOneWidget);
    expect(find.text('TSN 151'), findsNothing);
    await done(tester);
  });

  testWidgets(
      'card rows: Up = their switch, then the row above; OK flips Movies '
      '(owner on 1140: its switch was out of reach)', (tester) async {
    await pump(tester);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'TSN 1');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'TSN Story vod');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focused(), 'switch', reason: "Movies' own switch");
    await press(tester, LogicalKeyboardKey.select);
    expect(find.byKey(const ValueKey('moviesg_vod1')), findsOneWidget,
        reason: 'Movies as a grid');
    expect(storage.getSearchViews()['movies'], 'list');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focused(), 'TSN 1', reason: 'the row above');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focused(), 'switch', reason: "Live TV's switch");
    await done(tester);
  });

  // Owner on Apple TV 1144: "for VOD and tv shows (media hub included)
  // users would prefer a grid type instead of list. And use either the
  // normal poster or 16:9 if it's on for them."
  String film(int i) {
    final n = i + 1;
    return 'TSN Film ${n <= 26 ? String.fromCharCode(64 + n) : 'Z${String.fromCharCode(38 + n)}'}';
  }

  PosterCard gridCard(WidgetTester tester, int i) =>
      tester.widget<PosterCard>(find.byKey(ValueKey('moviesg_vod${i + 1}')));

  // Cards a line on the 1280-wide test screen: a card is its width + 12,
  // the lines have 10 on each side.
  int columns(WidgetTester tester) =>
      ((1280 - 20) / (gridCard(tester, 0).cardWidth + 12)).floor();

  testWidgets('Movies as a grid: the switch says Grid, lines of posters',
      (tester) async {
    await pump(tester, vod: 30, views: {'movies': 'list'});
    expect(find.text('Grid'), findsWidgets);
    expect(find.byType(SearchTitleTile), findsNothing);
    final card = gridCard(tester, 0);
    expect(card.wideStyle, isFalse);
    expect(card.cardWidth / card.cardPosterHeight,
        closeTo(PosterCard.width / PosterCard.posterHeight, 0.01),
        reason: 'a poster');
    final cols = columns(tester);
    final first = tester.getTopLeft(find.byKey(const ValueKey('moviesg_vod1')));
    final below =
        tester.getTopLeft(find.byKey(ValueKey('moviesg_vod${cols + 1}')));
    expect(below.dx, first.dx, reason: 'the next line starts under it');
    expect(below.dy, greaterThan(first.dy));
    final beside = tester.getTopLeft(find.byKey(ValueKey('moviesg_vod$cols')));
    expect(beside.dy, first.dy, reason: 'the line holds $cols');
    await done(tester);
  });

  testWidgets(
      'the remote in a grid: Down / Up a line, Right / Left wrap, Left at '
      'the first card = the switch, Down onto a short line = its last card',
      (tester) async {
    await pump(tester, vod: 30, views: {'movies': 'list'});
    final cols = columns(tester);
    // 30 cards leave a short third line for 11 to 14 a line.
    expect(cols, inInclusiveRange(11, 14));
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'TSN 1');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), film(0), reason: "the grid's first card");
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), film(cols), reason: 'one line down');
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focused(), film(cols - 1), reason: 'Left at a line start wraps');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focused(), film(cols), reason: 'Right at a line end wraps');
    for (var k = 1; k < cols; k++) {
      await press(tester, LogicalKeyboardKey.arrowRight);
    }
    expect(focused(), film(2 * cols - 1), reason: 'end of line 2');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), film(29), reason: 'the short last line: its last card');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focused(), film(29 - cols));
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focused(), film(29 - 2 * cols));
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focused(), 'switch', reason: 'Up past the first line');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), film(0));
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focused(), 'switch', reason: 'Left at the first card');
    await done(tester);
  });

  testWidgets('Wide cards on: the grid shows 16:9 cards, fewer a line',
      (tester) async {
    await pump(tester, vod: 12, views: {'movies': 'list'}, wide: true);
    final card = gridCard(tester, 0);
    expect(card.wideStyle, isTrue);
    expect(card.cardWidth / card.cardPosterHeight, closeTo(16 / 9, 0.01));
    final cols = columns(tester);
    expect(cols, lessThan(6));
    final first = tester.getTopLeft(find.byKey(const ValueKey('moviesg_vod1')));
    final below =
        tester.getTopLeft(find.byKey(ValueKey('moviesg_vod${cols + 1}')));
    expect(below.dx, first.dx);
    // The row view stays posters.
    await tester.tap(find.byType(SearchViewSwitch).at(1));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<PosterCard>(find.widgetWithText(PosterCard, film(0)))
            .wideStyle,
        isFalse);
    await done(tester);
  });

  // Apple session's review: the sizes the owner sees. The Apple TV draws on
  // a 960x540 canvas (TvCanvas); an Android TV box at 1080p. Cards at a TV's
  // size (not a computer's x1.26), Wide cards off and on.
  for (final size in const [Size(960, 540), Size(1920, 1080)]) {
    for (final wide in const [false, true]) {
      testWidgets(
          'TV ${size.width.toInt()}x${size.height.toInt()}, wide cards '
          '$wide: the grid fits and the remote moves line by line',
          (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        await pump(tester,
            vod: 25,
            views: {'movies': 'list'},
            tv: true,
            wide: wide,
            size: size);
        // On TV the field takes typing after OK (TvTextFieldGate).
        await press(tester, LogicalKeyboardKey.select);
        await tester.enterText(find.byType(TextField), 'tsn');
        // Results follow the text once typing pauses.
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
        // The keyboard closes (Back on the remote): the field is read-only
        // again and Down goes to the results.
        TvTextFieldGate.stopEditing(FocusManager.instance.primaryFocus!);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'nothing overflows');
        final card = gridCard(tester, 0);
        expect(card.wideStyle, wide);
        expect(
            card.cardWidth, wide ? PosterCard.wideStyleWidth : PosterCard.width,
            reason: "a TV's card size");
        final cols = ((size.width - 20) / (card.cardWidth + 12)).floor();
        // The whole line is on screen.
        final last =
            tester.getTopRight(find.byKey(ValueKey('moviesg_vod$cols')));
        expect(last.dx, lessThanOrEqualTo(size.width));
        await press(tester, LogicalKeyboardKey.arrowDown);
        expect(focused(), 'TSN 1');
        await press(tester, LogicalKeyboardKey.arrowDown);
        expect(focused(), film(0));
        await press(tester, LogicalKeyboardKey.arrowDown);
        expect(focused(), film(cols), reason: 'one line down ($cols a line)');
        await press(tester, LogicalKeyboardKey.arrowRight);
        expect(focused(), film(cols + 1));
        await press(tester, LogicalKeyboardKey.arrowUp);
        expect(focused(), film(1));
        expect(tester.takeException(), isNull);
        debugDefaultTargetPlatformOverride = null;
        await done(tester);
      });
    }
  }

  // Discord suggestion "Program search" ("like on Tivimate").
  Future<void> programmesIn(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'programmes: a row after Live TV, on the viewer\'s own channels, '
      'saying when', (tester) async {
    await pump(tester, programmes: true);
    await programmesIn(tester);
    expect(
        tester
            .widgetList<PosterCard>(find.byType(PosterCard))
            .map((p) => p.title),
        [
          'TSN 1', 'TSN 2', 'TSN 3', //
          'TSN Hockey', 'TSN SportsCentre', // not TSN Replay
          'TSN Story vod', 'TSN Story series',
        ]);
    final onNow = tester
        .widget<PosterCard>(find.widgetWithText(PosterCard, 'TSN Hockey'));
    expect(onNow.sourceLabel, startsWith('On now · '));
    expect(onNow.sourceLabel, endsWith(' · TSN 1'));
    final later = tester.widget<PosterCard>(
        find.widgetWithText(PosterCard, 'TSN SportsCentre'));
    expect(later.sourceLabel, isNot(contains('On now')));
    expect(later.sourceLabel, endsWith(' · TSN 2'));
    expect(find.text('Programmes'), findsOneWidget);
    await done(tester);
  });

  // 2026-12-08: opening Search read every title of the guide (4.6 s on the
  // Homatics, 241 s on a Fire Stick during a guide update).
  testWidgets('programmes: opening Search asks the guide nothing; 3 letters do',
      (tester) async {
    await pump(tester, programmes: true, text: null);
    await tester.pump(const Duration(seconds: 2));
    expect(epg.calls, 0, reason: 'nothing typed');
    await tester.enterText(find.byType(TextField), 'ts');
    // Results follow the text once typing pauses.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(epg.calls, 0, reason: 'two letters');
    await tester.enterText(find.byType(TextField), 'tsn');
    // Results follow the text once typing pauses.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(epg.calls, 1);
    await done(tester);
  });

  // LOG-EV8DPH (owner's work Fire Stick, 2026-12-08): every keystroke
  // rebuilt the page (425-517 ms) and asked the catalog again, queries
  // queueing up behind each other.
  testWidgets('typing quickly asks once, when typing pauses', (tester) async {
    await pump(tester, programmes: true, text: null);
    for (final t in ['t', 'ts', 'tsn', 'tsn h', 'tsn ho']) {
      await tester.enterText(find.byType(TextField), t);
      await tester.pump(const Duration(milliseconds: 120));
    }
    expect(epg.asked, isEmpty, reason: 'still typing');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(epg.asked, ['tsn ho']);
    await done(tester);
  });

  testWidgets("the keyboard's search key doesn't wait for the pause",
      (tester) async {
    await pump(tester, programmes: true, text: null);
    await tester.enterText(find.byType(TextField), 'tsn');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(epg.asked, ['tsn']);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(epg.asked, ['tsn'], reason: 'asked once');
    await done(tester);
  });

  testWidgets('a slow answer: words typed meanwhile wait, the newest only',
      (tester) async {
    await pump(tester, programmes: true, text: null);
    final gate = epg.gate = Completer<void>();
    Future<void> typeAndPause(String t) async {
      await tester.enterText(find.byType(TextField), t);
      await tester.pump(const Duration(milliseconds: 400));
    }

    await typeAndPause('tsn');
    await typeAndPause('tsn h');
    await typeAndPause('tsn ho');
    expect(epg.asked, ['tsn'], reason: 'one at a time');
    epg.gate = null;
    gate.complete();
    await tester.pumpAndSettle();
    expect(epg.asked, ['tsn', 'tsn ho'], reason: 'the newest words only');
    await done(tester);
  });

  // cillfog (Discord) and the owner, 2026-12-08: sort the results, filter
  // them by years.
  testWidgets('Movies: Sort and Year chips; newest first, a decade',
      (tester) async {
    await pump(tester, years: [1984, 2019, 1999, null]);
    expect(find.byType(GlassFilterChip), findsNWidgets(4),
        reason: 'Movies and TV Shows each: Sort, Year');
    List<String> films() => [
          for (final p
              in tester.widgetList<PosterCard>(find.byType(PosterCard)))
            if (p.title.startsWith('TSN Film')) p.title
        ];
    expect(films(), hasLength(4));

    await tester.tap(find.widgetWithText(GlassFilterChip, 'Sort').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Newest first'));
    await tester.pumpAndSettle();
    expect(films(), [
      'TSN Film B (2019)',
      'TSN Film C (1999)',
      'TSN Film A (1984)',
      'TSN Film D',
    ]);
    expect(storage.getSearchSorts()['movies'], 'newest');

    await tester.tap(find.widgetWithText(GlassFilterChip, 'Year').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('1990s'));
    await tester.pumpAndSettle();
    expect(films(), ['TSN Film C (1999)']);
    await done(tester);
  });

  testWidgets('years from TMDB regroup the cards (Best match, no filter)',
      (tester) async {
    SearchScreen.debugYearService = _Years.new;
    addTearDown(() => SearchScreen.debugYearService = null);
    // The Year picked in an earlier test is kept for the app run.
    SearchScreen.debugForgetYears();
    await pump(tester, vodNames: ['TSN Film', 'TSN Film (1999)']);
    int films() => tester
        .widgetList<PosterCard>(find.byType(PosterCard))
        .where((p) => p.title.startsWith('TSN Film'))
        .length;
    expect(films(), 2, reason: 'undated apart from dated');
    await tester.tap(find.widgetWithText(GlassFilterChip, 'Year').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('All years'));
    await tester.pumpAndSettle();
    expect(films(), 1);
    await done(tester);
  });

  testWidgets('the remote: switch, Sort, Year; Down = the results',
      (tester) async {
    await pump(tester, years: [1984, 2019]);
    final sw = tester
        .widgetList<SearchViewSwitch>(find.byType(SearchViewSwitch))
        .elementAt(1); // Live TV's first, then Movies'
    sw.focusNode.requestFocus();
    await tester.pumpAndSettle();
    String chip() {
      final f = FocusManager.instance.primaryFocus;
      final c = f?.context?.findAncestorWidgetOfExactType<GlassFilterChip>();
      return c?.label ?? '?';
    }

    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(chip(), 'Sort');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(chip(), 'Year');
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(chip(), 'Sort');
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(sw.focusNode.hasPrimaryFocus, isTrue);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), startsWith('TSN Film'));
    await done(tester);
  });

  testWidgets('programmes as a list: lines, the one on now with its progress',
      (tester) async {
    await pump(tester, programmes: true, views: {'programmes': 'list'});
    await programmesIn(tester);
    expect(find.byType(SearchProgrammeTile), findsNWidgets(2));
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    // Live TV's switch first, then the programmes': a List, not a Grid.
    expect(tester.widget<SearchViewSwitch>(find.byType(SearchViewSwitch).at(1)),
        isA<SearchViewSwitch>().having((s) => s.grid, 'grid', isFalse));
    await done(tester);
  });

  testWidgets('TV: the search field shows a ring while the remote is on it',
      (tester) async {
    await pump(tester, tv: true);
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.decoration!.focusedBorder, isA<OutlineInputBorder>());
    await done(tester);
  });
}
