// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/screens/search_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/archive_stream_session.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/gold_tag.dart';
import 'package:nox_iptv/widgets/poster_card.dart';
import 'package:nox_iptv/widgets/search_source_menu.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Channel _channel(String category, String name) => Channel(
    id: '$category:$name',
    rawId: '$category:$name',
    playlistId: 'p',
    name: name,
    group: category,
    url: 'https://example.test/${Uri.encodeComponent(name)}');

/// M3U playlists (no catalog database): Search filters these itself.
class _Playlists extends PlaylistManager {
  _Playlists(super.storage, super.catalogDb);
  static final _byCategory = {
    'tv': [_channel('tv', 'Dune TV HD'), _channel('tv', 'Dune TV 4K')],
    'vod': [
      _channel('vod', '4K: Dune (2021)'),
      _channel('vod', 'Dune (1984)'),
      _channel('vod', '4KDV: Dune (2021)'),
      _channel('vod', 'Dune (2021)'),
    ],
    'series': [_channel('series', 'Dune: Prophecy (2024)')],
  };
  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      _byCategory[category] ?? const [];
}

/// One Media Hub source answering two copies of the same film.
class _Hub extends ArchiveService {
  _Hub(super.storage);
  static const source =
      ArchiveSource(manifestUrl: 'https://hub.test/manifest.json', name: 'Hub');

  @override
  List<ArchiveSource> get enabledSources => const [source];

  @override
  Future<List<ArchiveRow>> searchRows(ArchiveType type, String q,
      {bool? underOther,
      void Function(List<ArchiveRow>)? onRows,
      void Function(String, String, ArchiveSourceStatus)? onStatus,
      bool Function()? isCurrent}) async {
    if (type != ArchiveType.movie) return const [];
    return const [
      ArchiveRow(
        source: source,
        catalog: ArchiveCatalog(
            type: ArchiveType.movie, id: 'search', name: 'Search'),
        items: [
          ArchiveMeta(id: 'tt1160419', type: ArchiveType.movie, name: 'Dune'),
          ArchiveMeta(
              id: 'tt9999999', type: ArchiveType.movie, name: '4K: Dune'),
        ],
      ),
    ];
  }
}

bool _focusedInside(Finder finder) {
  final focus = FocusManager.instance.primaryFocus?.context;
  if (focus == null) return false;
  final target = finder.evaluate().single;
  var inside = false;
  focus.visitAncestorElements((e) {
    if (e == target) inside = true;
    return !inside;
  });
  return inside || focus == target;
}

void main() {
  testWidgets('Choose a source: first row focused, D-pad + OK picks a copy',
      (tester) async {
    int? picked = -1;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () async {
              picked = await showSearchSourceMenu(context,
                  title: 'Dune (2021)',
                  options: const [
                    SearchSourceOption(
                        source: 'IPTV',
                        title: '4KDV: Dune (2021)',
                        quality: '4K DV'),
                    SearchSourceOption(
                        source: 'IPTV',
                        title: '4K: Dune (2021)',
                        quality: '4K'),
                    SearchSourceOption(source: 'IPTV', title: 'Dune (2021)'),
                  ]);
            },
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Dune (2021)'), findsWidgets);
    expect(find.text('Choose a source · 3 available'), findsOneWidget);
    expect(find.text('4KDV: Dune (2021)'), findsOneWidget);
    expect(tester.widgetList<GoldTag>(find.byType(GoldTag)).map((t) => t.label),
        ['4K DV', '4K']);
    expect(
        _focusedInside(find.byKey(const ValueKey('search-source-0'))), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(
        _focusedInside(find.byKey(const ValueKey('search-source-1'))), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(picked, 1);
    expect(find.text('Choose a source · 3 available'), findsNothing);

    // Touch / mouse: a tap picks; Back (Escape) picks nothing.
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dune (2021)').last);
    await tester.pumpAndSettle();
    expect(picked, 2);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(picked, isNull);
  });

  testWidgets(
      'Search: IPTV movie copies are one result with a source menu; live '
      'channels and Media Hub stay as they were', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    // Written for the card rows; Live TV opens as a list since 2026-12-02.
    await storage.setSearchViews({'live': 'row'});
    final prefs = AppPreferences(storage);
    await prefs.init();
    final playlists = _Playlists(storage, CatalogDatabase());
    final hub = _Hub(storage);
    tester.view.physicalSize = const Size(1600, 1800);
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
    await tester.enterText(find.byType(TextField), 'dune');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    final cards = tester.widgetList<PosterCard>(find.byType(PosterCard));
    expect(cards.map((p) => p.title), [
      // Live TV: never grouped.
      'Dune TV HD', 'Dune TV 4K',
      // Movies: the 2021 copies are one result where its best-matching
      // copy ranked ("Dune (2021)" after "Dune (1984)"); 1984 is another film.
      'Dune (1984)', 'Dune (2021)',
      // TV Shows: one copy = its own name, as before.
      'Dune: Prophecy (2024)',
      // Media Hub: its own results, untouched.
      'Dune', '4K: Dune',
    ]);
    final grouped = cards.firstWhere((p) => p.title == 'Dune (2021)');
    expect(grouped.sourceLabel, '3 sources');
    expect(grouped.tag, '4K DV');
    final single = cards.firstWhere((p) => p.title == 'Dune (1984)');
    expect(single.sourceLabel, isNull);
    expect(single.tag, isNull);

    // OK / tap on the card (a computer's click only focuses it, so call the
    // card's own open; the menu's keys and taps are covered above).
    grouped.onTap();
    await tester.pumpAndSettle();
    expect(find.text('Choose a source · 3 available'), findsOneWidget);
    expect(tester.widgetList<GoldTag>(find.byType(GoldTag)).map((t) => t.label),
        ['4K DV', '4K']);
    // One playlist: every row says IPTV, the provider's names below.
    expect(find.text('IPTV'), findsNWidgets(3));
    for (final name in ['4KDV: Dune (2021)', '4K: Dune (2021)']) {
      expect(find.text(name), findsOneWidget);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Choose a source · 3 available'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    playlists.dispose();
    hub.dispose();
    prefs.dispose();
  });
}
