import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/screens/movie_detail_screen.dart';
import 'package:nox_iptv/screens/series_detail_screen.dart';
import 'package:nox_iptv/screens/settings/settings_catalog.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/widgets/phone_pill_bar.dart';
import 'package:nox_iptv/widgets/poster_card.dart';
import 'package:nox_iptv/widgets/section_label.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'wide_guide_back_test.dart' show GuideEpg, GuidePlaylist;

/// Favourite movies and shows as PlaylistManager lists them; a star
/// toggled off leaves its row.
class _FavouritesPlaylist extends GuidePlaylist {
  _FavouritesPlaylist(super.storage, {bool empty = false})
      : movies = empty
            ? []
            : [
                for (final (i, name) in ['Film A', 'Film B'].indexed)
                  Channel(
                      id: 'p::xt_vod_$i',
                      rawId: 'xt_vod_$i',
                      playlistId: 'p',
                      name: name,
                      group: 'Action',
                      isFavorite: true,
                      url: 'https://example.com/$i.mp4'),
              ],
        shows = empty
            ? []
            : [
                XtreamSeries(
                    seriesId: 7,
                    playlistId: 'p',
                    name: 'Show C',
                    categoryId: '1',
                    isFavorite: true),
              ];

  final List<Channel> movies;
  final List<XtreamSeries> shows;

  @override
  List<Channel> get favoriteMovies => [
        for (final c in movies)
          if (c.isFavorite) c
      ];
  @override
  List<XtreamSeries> get favoriteSeries => [
        for (final s in shows)
          if (s.isFavorite) s
      ];
  @override
  bool get hasCatalogDb => true;
  @override
  Future<void> ensureFavoriteCatalogLoaded() async {}
  @override
  Future<void> toggleFavorite(Channel channel) async {
    channel.isFavorite = !channel.isFavorite;
    notifyListeners();
  }

  @override
  Future<void> toggleSeriesFavorite(XtreamSeries series) async {
    series.isFavorite = !series.isFavorite;
    notifyListeners();
  }
}

/// Records the title pages opened and takes them away again (they'd load
/// their details).
class _TitleRoutes extends NavigatorObserver {
  final opened = <String>[];
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute == null || route is! MaterialPageRoute) return;
    final page = route.builder(navigator!.context);
    if (page is MovieDetailScreen) {
      opened.add(page.channel.name);
    } else if (page is SeriesDetailScreen) {
      opened.add(page.series.name);
    } else {
      return;
    }
    scheduleMicrotask(() => navigator!.removeRoute(route));
  }
}

/// Settings > Appearance > Tabs > Favourites (owner, 2026-12-05: "add a
/// toggle to put movies and tv shows favorites to the main tab along that
/// feature"): off by default; on, a tab after TV Shows with a row of
/// favourite movies and a row of favourite shows.
void main() {
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
  });

  Future<(AppPreferences, _FavouritesPlaylist, _TitleRoutes)> pumpHome(
      WidgetTester tester,
      {bool on = true,
      bool empty = false,
      String tabs = 'column',
      Size size = const Size(1280, 720),
      bool television = true}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({AppConstants.keyShowClock: false});
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = television;
    prefs.guideViewMode = 'timeline';
    prefs.guideFullVideo = false;
    prefs.setMainTabs(tabs);
    if (on) prefs.setShowFavouritesTab(true);
    final playlist = _FavouritesPlaylist(storage, empty: empty);
    final playback = PlaybackService(storage, playlist);
    final epg = GuideEpg(storage);
    final viewers = ViewerProfileService(storage, playlist, playback);
    final routes = _TitleRoutes();
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: storage),
          ChangeNotifierProvider.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider.value(value: playback),
          ChangeNotifierProvider<EpgService>.value(value: epg),
          ChangeNotifierProvider.value(value: viewers),
          ChangeNotifierProvider(create: (_) => ArchiveService(storage)),
        ],
        child: MaterialApp(
            navigatorObservers: [appRouteObserver, routes],
            home: const TvHomeScreen())));
    await tester.pumpAndSettle();
    // The launch update check's delay, in test time (no request is made).
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 16));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 20));
      playback.dispose();
      viewers.dispose();
      playlist.dispose();
      prefs.dispose();
      epg.dispose();
      await tester.pump();
    });
    return (prefs, playlist, routes);
  }

  /// The tabs column's row for [tab] (its own focus node).
  Finder tabRow(String tab) => find.byWidgetPredicate((w) =>
      w.runtimeType.toString() == '_SelectableRow' &&
      ((w as dynamic).focusNode as FocusNode?)?.debugLabel == 'tv-tab-$tab');

  Finder favouritesRow() => tabRow(AppPreferences.favouritesTab);

  /// The groups rail's entry [label] (not the tabs column's row).
  Finder railRow(String label) => find.byWidgetPredicate((w) =>
      w.runtimeType.toString() == '_SelectableRow' &&
      (w as dynamic).label == label &&
      !(((w as dynamic).focusNode as FocusNode?)?.debugLabel ?? '')
          .startsWith('tv-tab-'));

  /// A poster row's title.
  Finder rowTitle(String title) => find.widgetWithText(SectionLabel, title);

  /// A poster (not the hero over the rows, which names the last one
  /// focused).
  Finder poster(String title) =>
      find.descendant(of: find.byType(PosterCard), matching: find.text(title));

  Future<void> key(WidgetTester tester, LogicalKeyboardKey k) async {
    await tester.sendKeyEvent(k);
    await tester.pumpAndSettle();
  }

  String? focused() => FocusManager.instance.primaryFocus?.debugLabel;

  /// OK on On Demand in the tabs column: its choices unfold (folded until
  /// then, owner 1243), the remote on the current one.
  Future<void> unfold(WidgetTester tester) async {
    final onDemand = find.byWidgetPredicate((w) =>
        w.runtimeType.toString() == '_SelectableRow' &&
        (w as dynamic).label == 'On Demand');
    ((tester.widget(onDemand) as dynamic).focusNode as FocusNode)
        .requestFocus();
    await tester.pumpAndSettle();
    await key(tester, LogicalKeyboardKey.enter);
  }

  /// The Favourites tab from its row in the tabs column, by remote.
  Future<void> openTab(WidgetTester tester) async {
    await unfold(tester);
    ((tester.widget(favouritesRow()) as dynamic).focusNode as FocusNode)
        .requestFocus();
    await tester.pumpAndSettle();
    await key(tester, LogicalKeyboardKey.enter);
  }

  testWidgets('off by default: no tab in the tabs column or the top pill',
      (tester) async {
    final (prefs, _, _) = await pumpHome(tester, on: false);
    expect(prefs.showFavouritesTab, isFalse);
    await unfold(tester);
    expect(tabRow('TV Shows'), findsOneWidget);
    expect(favouritesRow(), findsNothing);
    prefs.setMainTabs('pill');
    await tester.pumpAndSettle();
    // On Demand's choices (the sub-pill, shown on one of them): no
    // Favourites.
    await tester.tap(find.byKey(const ValueKey('top-pill-ondemand')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('top-sub-pill-ondemand:TV Shows')),
        findsOneWidget);
    expect(
        find.byKey(const ValueKey(
            'top-sub-pill-ondemand:${AppPreferences.favouritesTab}')),
        findsNothing);
  });

  testWidgets('on: the tab sits after TV Shows, before Media Hub',
      (tester) async {
    final (prefs, _, _) = await pumpHome(tester);
    await unfold(tester);
    expect(favouritesRow(), findsOneWidget);
    expect(
        find.descendant(of: favouritesRow(), matching: find.text('Favourites')),
        findsOneWidget);
    final shows = tester.getTopLeft(tabRow('TV Shows')).dy;
    final favourites = tester.getTopLeft(favouritesRow()).dy;
    final hub = tester.getTopLeft(find.text('Media Hub')).dy;
    expect(shows < favourites && favourites < hub, isTrue);
    // Nothing to show with Movies and TV Shows both hidden.
    prefs.setHideMovies(true);
    prefs.setHideShows(true);
    await tester.pumpAndSettle();
    expect(favouritesRow(), findsNothing);
  });

  testWidgets("top pill: its slot after Series, in On Demand's sub-pill",
      (tester) async {
    await pumpHome(tester, tabs: 'pill');
    await tester.tap(find.byKey(const ValueKey('top-pill-ondemand')));
    await tester.pumpAndSettle();
    final slot = find.byKey(const ValueKey(
        'top-sub-pill-ondemand:${AppPreferences.favouritesTab}'));
    expect(slot, findsOneWidget);
    expect(
        tester
            .getTopLeft(
                find.byKey(const ValueKey('top-sub-pill-ondemand:TV Shows')))
            .dx,
        lessThan(tester.getTopLeft(slot).dx));
    // Under the main pill (On Demand's sub-pill), not one of its slots.
    expect(
        tester.getTopLeft(slot).dy,
        greaterThan(
            tester.getTopLeft(find.byKey(const ValueKey('top-pill-hub'))).dy));
    await tester.tap(slot);
    await tester.pumpAndSettle();
    expect(poster('Film A'), findsOneWidget);
    expect(poster('Show C'), findsOneWidget);
  });

  testWidgets(
      'favourite movies and shows in two rows; the remote reaches them and '
      'OK opens them', (tester) async {
    final (_, _, routes) = await pumpHome(tester);
    await openTab(tester);
    // The rail: Movies, TV Shows. The rows: Movies, TV Shows.
    expect(poster('Film A'), findsOneWidget);
    expect(poster('Film B'), findsOneWidget);
    expect(poster('Show C'), findsOneWidget);
    expect(railRow('Movies'), findsOneWidget);
    expect(railRow('TV Shows'), findsOneWidget);
    expect(rowTitle('Movies'), findsOneWidget);
    expect(rowTitle('TV Shows'), findsOneWidget);
    expect(tester.getTopLeft(rowTitle('Movies')).dy,
        lessThan(tester.getTopLeft(rowTitle('TV Shows')).dy));
    expect(find.text("What's New"), findsNothing);
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(focused(), 'first-group-row', reason: 'the rail: Movies');
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(focused(), 'row-__favourite_movies__-first');
    await key(tester, LogicalKeyboardKey.enter);
    expect(routes.opened, ['Film A']);
    await key(tester, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'row-__favourite_shows__-first');
    await key(tester, LogicalKeyboardKey.enter);
    expect(routes.opened, ['Film A', 'Show C']);
    // Back walks out: content -> rail -> tabs.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(focused(), 'first-group-row');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    // On Demand's row: its choices fold when the remote leaves them.
    expect(focused(), 'tv-tab-#ondemand');
  });

  testWidgets('phone: in the bottom pill; Movies opens the posters page',
      (tester) async {
    await pumpHome(tester, size: const Size(390, 844), television: false);
    final slot = find.descendant(
        of: find.byType(PhonePillBar), matching: find.text('Favourites'));
    expect(slot, findsOneWidget);
    await tester.tap(slot);
    await tester.pumpAndSettle();
    expect(poster('Film A').hitTestable(), findsNothing,
        reason: 'the Movies / TV Shows page first, like the other tabs');
    await tester.tap(railRow('Movies'));
    await tester.pumpAndSettle();
    expect(poster('Film A').hitTestable(), findsOneWidget);
    expect(poster('Show C'), findsOneWidget, reason: 'the row below');
  });

  testWidgets('the rail jumps to the shows row', (tester) async {
    await pumpHome(tester);
    await openTab(tester);
    await tester.tap(railRow('TV Shows'));
    await tester.pumpAndSettle();
    expect(focused(), 'row-__favourite_shows__-first');
  });

  testWidgets('hold OK on a poster: Remove from Favourites takes it off',
      (tester) async {
    final (_, playlist, _) = await pumpHome(tester);
    await openTab(tester);
    await key(tester, LogicalKeyboardKey.arrowRight);
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(focused(), 'row-__favourite_movies__-first');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('Remove from Favourites'), findsOneWidget);
    await tester.tap(find.text('Remove from Favourites'));
    await tester.pumpAndSettle();
    expect(playlist.movies.first.isFavorite, isFalse);
    expect(poster('Film A'), findsNothing, reason: 'gone at once');
    expect(poster('Film B'), findsOneWidget);
    // The last show off: its row goes too.
    playlist.shows.single.isFavorite = false;
    playlist.notifyListeners();
    await tester.pumpAndSettle();
    expect(poster('Show C'), findsNothing);
    expect(rowTitle('TV Shows'), findsNothing);
    expect(railRow('TV Shows'), findsOneWidget, reason: 'the rail keeps it');
  });

  testWidgets('no favourites: says so, the rail too', (tester) async {
    await pumpHome(tester, empty: true);
    await openTab(tester);
    expect(find.text('No favourites yet.'), findsOneWidget);
    await tester.tap(railRow('Movies'));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.text('No favourites yet.'), findsNWidgets(2));
  });

  testWidgets('a hidden Movies tab keeps its row and rail entry out',
      (tester) async {
    final (prefs, _, _) = await pumpHome(tester);
    prefs.setHideMovies(true);
    await tester.pumpAndSettle();
    await openTab(tester);
    expect(poster('Film A'), findsNothing);
    expect(poster('Show C'), findsOneWidget);
    expect(railRow('Movies'), findsNothing);
    expect(rowTitle('Movies'), findsNothing);
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(focused(), 'first-group-row', reason: 'TV Shows is first now');
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(focused(), 'row-__favourite_shows__-first');
  });

  testWidgets('Settings > Appearance > Tabs has the switch, off by default',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    late List<SettingsCategory> categories;
    Future<SettingsToggle?> toggle() async {
      await tester.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: storage),
          ChangeNotifierProvider.value(value: prefs),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(builder: (context) {
              categories =
                  SettingsCatalog(context, refresh: () {}).build().toList();
              return const SizedBox();
            }),
          ),
        ),
      ));
      return categories
          .firstWhere((c) => c.id == 'appearance')
          .items
          .whereType<SettingsToggle>()
          .where((i) => i.id == 'tab_favourites')
          .firstOrNull;
    }

    final row = await toggle();
    expect(row, isNotNull);
    expect(row!.value, isFalse);
    expect(
        categories
            .firstWhere((c) => c.id == 'appearance')
            .sections
            .firstWhere((s) => s.items.contains(row))
            .title,
        'Tabs');
    row.onChanged(true);
    expect(prefs.showFavouritesTab, isTrue);
    expect(storage.getShowFavouritesTab(), isTrue);
    expect(prefs.isTabHidden(AppPreferences.favouritesTab), isFalse);
    // Movies and TV Shows both hidden: no switch, no tab.
    prefs.setHideMovies(true);
    prefs.setHideShows(true);
    expect(await toggle(), isNull);
    expect(prefs.isTabHidden(AppPreferences.favouritesTab), isTrue);
    prefs.dispose();
  });
}
