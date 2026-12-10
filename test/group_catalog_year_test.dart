import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/screens/group_catalog_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/glass_filter_chip.dart';
import 'package:nox_iptv/widgets/poster_card.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Expand catalog's Year menu (Discord suggestion, 2026-12-05): "when in a
/// movie category ie crime, add a separate year selection so you can choose
/// which year ie 1980 etc and then choose the drop down with rating and a-z
/// order". Decades and years, the Sort still applies, the remote reaches it.
class _Catalog extends CatalogDatabase {
  _Catalog({this.movies = const [], this.shows = const []});
  final List<Channel> movies;
  final List<XtreamSeries> shows;

  @override
  Future<List<Channel>> getVodCategory(String playlistId, String categoryName,
          {int? limit, String? orderBy}) async =>
      movies;

  @override
  Future<List<XtreamSeries>> getSeriesCategory(
          String playlistId, String categoryName,
          {int? limit, String? orderBy}) async =>
      shows;
}

Channel _movie(String name, {String? rating, DateTime? released}) => Channel(
      id: 'p::$name',
      rawId: name,
      playlistId: 'p',
      name: name,
      group: 'Crime',
      url: 'https://x/${name.hashCode}.mkv',
      onDemand: true,
      rating: rating,
      releaseDate: released,
    );

final _crime = [
  _movie('Scarface (1983)', rating: '8.3'),
  _movie('Heat (1995)', rating: '8.3'),
  _movie('EN | The Untouchables - 1987', rating: '7.9'),
  _movie('Casino', rating: '8.2', released: DateTime(1995, 11, 22)),
  _movie('Thief', rating: '7.4'),
  _movie('Blade Runner 2049', rating: '8.0', released: DateTime(2017, 10, 6)),
  _movie('Goodfellas [1990]', rating: '8.7'),
  _movie('Body Double (1984)', rating: '8.5'),
];

Future<void> _open(WidgetTester tester, CatalogDatabase catalog,
    {String category = 'vod',
    String title = 'Crime',
    Size size = const Size(1280, 720),
    bool tv = true}) async {
  SharedPreferences.setMockInitialValues({});
  final storage = StorageService();
  await storage.init();
  final prefs = AppPreferences(storage);
  await prefs.init();
  prefs.isTelevision = tv;
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MultiProvider(
    providers: [
      Provider.value(value: storage),
      Provider<CatalogDatabase>.value(value: catalog),
      ChangeNotifierProvider.value(value: prefs),
      ChangeNotifierProvider<PlaylistManager>(
          create: (_) => PlaylistManager(storage, catalog)),
    ],
    child: MaterialApp(
      home:
          GroupCatalogScreen(category: category, playlistId: 'p', title: title),
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pump();
  await tester.pumpAndSettle();
}

/// Opens a menu from its button and picks [choice] by tapping it.
Future<void> _pick(WidgetTester tester, String button, String choice) async {
  await tester.tap(find.text(button));
  await tester.pumpAndSettle();
  await tester.tap(find.text(choice));
  await tester.pumpAndSettle();
}

String? get _focused => FocusManager.instance.primaryFocus?.debugLabel;

List<String> _grid(WidgetTester tester) => [
      for (final card in tester.widgetList<PosterCard>(find.byType(PosterCard)))
        card.title
    ];

String? _focusedTitle(WidgetTester tester) {
  for (final card in tester.widgetList<PosterCard>(find.byType(PosterCard))) {
    if (card.focusNode?.hasFocus ?? false) return card.title;
  }
  return null;
}

void main() {
  testWidgets(
      'Year: decades and years, the Sort still applies, the remote '
      'reaches it', (tester) async {
    await _open(tester, _Catalog(movies: _crime));
    expect(find.text('Crime   ·   8 titles'), findsOneWidget);
    expect(find.text('Year'), findsOneWidget);

    // Entry focus is Back; Right walks to Sort, then Year; Left comes back.
    expect(_focused, 'catalog-back');
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(_focused, 'catalog-sort');
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(_focused, 'catalog-year');
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(_focused, 'catalog-year', reason: 'nothing past Year');
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    expect(_focused, 'catalog-back');
    await _press(tester, LogicalKeyboardKey.arrowRight);
    await _press(tester, LogicalKeyboardKey.arrowRight);

    // OK opens the menu: All years (focused), the decades, the years, newest
    // first; Blade Runner 2049 counts under TMDB's 2017, not the 2040s.
    await _press(tester, LogicalKeyboardKey.enter);
    expect(find.text('All years'), findsOneWidget);
    for (final label in ['2010s', '1990s', '1980s', '2017', '1995', '1983']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('2040s'), findsNothing);
    expect(find.text('2049'), findsNothing);
    final rows = [
      for (final t in ['2010s', '1990s', '1980s', '2017', '1995', '1990'])
        tester.getTopLeft(find.text(t)).dy
    ];
    expect(rows, [...rows]..sort(),
        reason: 'decades, then years, newest first');

    // Down three times (2010s, 1990s, 1980s), OK: the 1980s only.
    for (var i = 0; i < 3; i++) {
      await _press(tester, LogicalKeyboardKey.arrowDown);
    }
    await _press(tester, LogicalKeyboardKey.enter);
    expect(find.text('All years'), findsNothing, reason: 'the menu closed');
    expect(find.text('Crime   ·   3 titles'), findsOneWidget);
    expect(find.text('Year  ·  1980s'), findsOneWidget);
    expect(_grid(tester), [
      'Scarface (1983)',
      'EN | The Untouchables - 1987',
      'Body Double (1984)',
    ]);
    // The spotlight shows the first title, with the year from its name.
    expect(find.text('Scarface'), findsOneWidget);
    expect(find.text('1983   ·   ★ 8.3'), findsOneWidget);
    expect(_focused, 'catalog-year', reason: 'focus back on the button');

    // Down: the first title; Up from the top row: Sort.
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_focusedTitle(tester), 'Scarface (1983)');
    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(_focused, 'catalog-sort');

    // Sort (now a glass menu) orders what the Year kept.
    await _press(tester, LogicalKeyboardKey.enter);
    expect(find.text('Date added/updated'), findsOneWidget);
    await tester.tap(find.text('Rating (high to low)'));
    await tester.pumpAndSettle();
    expect(find.text('Sort  ·  Rating (high to low)'), findsOneWidget);
    expect(_grid(tester), [
      'Body Double (1984)',
      'Scarface (1983)',
      'EN | The Untouchables - 1987',
    ]);

    // One year: 1995 = Heat by its name and Casino by TMDB, by rating.
    await _pick(tester, 'Year  ·  1980s', '1995');
    expect(find.text('Crime   ·   2 titles'), findsOneWidget);
    expect(_grid(tester), ['Heat (1995)', 'Casino']);

    // The menu opens on the year in use, with its check.
    await tester.tap(find.text('Year  ·  1995'));
    await tester.pumpAndSettle();
    final focusedRow = FocusManager.instance.primaryFocus!.context!;
    expect(
        find.descendant(
            of: find.byWidget(focusedRow.widget), matching: find.text('1995')),
        findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget);

    // All years: everything back (Thief too), still by rating.
    await tester.tap(find.text('All years'));
    await tester.pumpAndSettle();
    expect(find.text('Crime   ·   8 titles'), findsOneWidget);
    expect(find.text('Year'), findsOneWidget);
    expect(_grid(tester).first, 'Goodfellas [1990]');
    expect(_grid(tester), contains('Thief'));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'the choice is kept for the group; nothing left = the filters '
      'text', (tester) async {
    await _open(tester, _Catalog(movies: _crime), title: 'Thrillers');
    await _pick(tester, 'Year', '1984');
    expect(_grid(tester), ['Body Double (1984)']);
    await tester.pumpWidget(const SizedBox());

    // Same group again (the app still running), its 1984 title gone.
    await _open(tester, _Catalog(movies: [_movie('Heat (1995)')]),
        title: 'Thrillers');
    expect(find.text('Year  ·  1984'), findsOneWidget);
    expect(find.text('Thrillers   ·   0 titles'), findsOneWidget);
    expect(find.text('No titles match these filters.'), findsOneWidget);

    // A 1984 the menu no longer lists: All years has the focus.
    await tester.tap(find.text('Year  ·  1984'));
    await tester.pumpAndSettle();
    final focused = FocusManager.instance.primaryFocus!.context!;
    expect(
        find.descendant(
            of: find.byWidget(focused.widget),
            matching: find.text('All years')),
        findsOneWidget);
    await _press(tester, LogicalKeyboardKey.enter);
    expect(find.text('Thrillers   ·   1 titles'), findsOneWidget);
    expect(_grid(tester), ['Heat (1995)']);

    // Another group starts with every year.
    await tester.pumpWidget(const SizedBox());
    await _open(tester, _Catalog(movies: _crime), title: 'Noir');
    expect(find.text('Year'), findsOneWidget);
    expect(find.text('Noir   ·   8 titles'), findsOneWidget);
  });

  testWidgets('TV Shows: the same Year menu', (tester) async {
    XtreamSeries show(int id, String name, {DateTime? released}) =>
        XtreamSeries(
            seriesId: id,
            playlistId: 'p',
            name: name,
            categoryId: '7',
            releaseDate: released);
    await _open(
        tester,
        _Catalog(shows: [
          show(1, 'Miami Vice (1984)'),
          show(2, 'The Wire (2002)'),
          show(3, 'The Sopranos', released: DateTime(1999, 1, 10)),
        ]),
        category: 'series',
        title: 'Crime Shows');
    expect(find.text('Crime Shows   ·   3 titles'), findsOneWidget);
    await _pick(tester, 'Year', '1990s');
    expect(_grid(tester), ['The Sopranos']);
    await _pick(tester, 'Year  ·  1990s', '2000s');
    expect(_grid(tester), ['The Wire (2002)']);
    expect(find.text('Crime Shows   ·   1 titles'), findsOneWidget);
  });

  testWidgets('Down from Year brings a scrolled grid back to its first title',
      (tester) async {
    await _open(
        tester,
        _Catalog(movies: [
          for (var i = 0; i < 80; i++) _movie('Film $i (${1940 + i})'),
        ]),
        title: 'Long');
    await tester.drag(find.byType(GridView), const Offset(0, -1500));
    await tester.pumpAndSettle();
    expect(find.text('Film 0 (1940)'), findsNothing, reason: 'scrolled away');
    // A mouse click on Year leaves the grid where it was.
    tester
        .widget<GlassFilterChip>(find.byType(GlassFilterChip).last)
        .focusNode
        .requestFocus();
    await tester.pump();
    expect(_focused, 'catalog-year');
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_focusedTitle(tester), 'Film 0 (1940)');
    expect(tester.getTopLeft(find.text('Film 0 (1940)')).dy, lessThan(720));
  });

  group('long names (English sort labels, this fork\'s only language)', () {
    setUp(() => L10n.apply('en'));
    tearDown(() => L10n.apply('en'));

    Future<void> chooseLongest(WidgetTester tester) async {
      await _pick(
          tester, 'Sort', 'Rating (high to low)');
      await _pick(tester, 'Year', '1980s');
      expect(tester.takeException(), isNull);
    }

    testWidgets('a TV: beside the title, a long label ends in …',
        (tester) async {
      await _open(tester, _Catalog(movies: _crime),
          title: 'Crime TV', size: const Size(960, 540));
      await chooseLongest(tester);
      final title = find.textContaining('Crime TV');
      final sort = find.byType(GlassFilterChip).first;
      expect(
          tester.getTopLeft(sort).dy, lessThan(tester.getBottomLeft(title).dy),
          reason: 'same bar as the title');
      expect(tester.getSize(title).width, greaterThan(250),
          reason: 'the group name keeps its room');
      expect(tester.getSize(sort).width, lessThan(300));
      expect(find.text('Crime TV   ·   3 titles'), findsOneWidget);
    });

    testWidgets('a phone: a row under the title, the choices alone, both fit',
        (tester) async {
      await _open(tester, _Catalog(movies: _crime),
          title: 'Crime Phone', size: const Size(390, 844), tv: false);
      await chooseLongest(tester);
      final title = find.textContaining('Crime Phone');
      final chips = find.byType(GlassFilterChip);
      expect(tester.getTopLeft(chips.first).dy,
          greaterThan(tester.getBottomLeft(title).dy));
      expect(tester.getBottomRight(chips.last).dx, lessThanOrEqualTo(390),
          reason: 'Year stays on screen beside the long sort');
      expect(find.text('1980s'), findsOneWidget);
      expect(find.text('Rating (high to low)'),
          findsOneWidget);
      expect(find.text('Crime Phone   ·   3 titles'), findsOneWidget);
    });
  });

  testWidgets('no year anywhere: the menu says there is nothing to filter by',
      (tester) async {
    await _open(tester, _Catalog(movies: [_movie('Heat'), _movie('Thief')]),
        title: 'Plain');
    await tester.tap(find.text('Year'));
    await tester.pumpAndSettle();
    expect(find.text('All years'), findsOneWidget);
    expect(
        find.text('These titles carry nothing to filter by.'), findsOneWidget);
    expect(find.text('Decade'), findsNothing);
  });
}
