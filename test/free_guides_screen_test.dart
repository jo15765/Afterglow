import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/screens/settings/free_guides_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/free_guides.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Settings > TV guide (EPG) > More guides > Free guides by country.
class _Playlists extends PlaylistManager {
  _Playlists(StorageService storage) : super(storage, CatalogDatabase());
  @override
  List<PlaylistProfile> get profiles => [
        PlaylistProfile(
            id: 'p',
            name: 'List',
            mode: 'm3u',
            m3uUrl: 'http://x/list.m3u',
            epgUrl: '',
            sortOrder: 0,
            createdAt: DateTime(2026),
            extraEpgUrls: const [
              'https://epgshare01.online/epgshare01/epg_ripper_FR1.xml.gz'
            ])
      ];
}

void main() {
  const base = 'https://epgshare01.online/epgshare01/';
  final guides = [
    for (final code in ['UK1', 'US2', 'FR1', 'BR1', 'BR2', 'BEIN1'])
      FreeGuide(
          code: code,
          url: '${base}epg_ripper_$code.xml.gz',
          bytes: 2908790,
          updated: DateTime.utc(2026, 11, 30, 11, 39)),
  ];

  setUp(() {
    FreeGuides.debugSetIndex(guides);
    FreeGuideFill.instance.debugReset();
  });
  tearDown(FreeGuides.debugReset);

  Future<void> pump(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    final playlists = _Playlists(storage);
    final epg = EpgService(storage);
    addTearDown(() {
      playlists.dispose();
      epg.dispose();
      prefs.dispose();
    });
    tester.view.physicalSize = const Size(1280, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: storage),
        ChangeNotifierProvider.value(value: prefs),
        ChangeNotifierProvider<PlaylistManager>.value(value: playlists),
        ChangeNotifierProvider<EpgService>.value(value: epg),
      ],
      child: const MaterialApp(home: FreeGuidesScreen(playlistId: 'p')),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('countries, the added one, networks; ticking counts files',
      (tester) async {
    await pump(tester);
    expect(find.text('Free guides by country'), findsWidgets);
    expect(find.text('Added to this playlist'), findsOneWidget);
    expect(find.text('🇫🇷  France'), findsOneWidget);
    expect(find.text('Countries'), findsOneWidget);
    expect(find.text('Networks and sports'), findsOneWidget);
    expect(find.text('📺  beIN'), findsOneWidget);
    expect(find.text('Add the ticked guides (0)'), findsOneWidget);

    // Brazil has two files: they count as two.
    await tester.tap(find.text('🇧🇷  Brazil'));
    await tester.pumpAndSettle();
    expect(find.text('Add the ticked guides (2)'), findsOneWidget);
    await tester.tap(find.text('🇬🇧  United Kingdom'));
    await tester.pumpAndSettle();
    expect(find.text('Add the ticked guides (3)'), findsOneWidget);
    await tester.tap(find.text('🇧🇷  Brazil'));
    await tester.pumpAndSettle();
    expect(find.text('Add the ticked guides (1)'), findsOneWidget);
  });

  testWidgets('while it works: the step; then the result and OK',
      (tester) async {
    await pump(tester);
    FreeGuideFill.instance.progress.value = const FreeGuideProgress(
        'p', FreeGuideStep.linking,
        names: ['United Kingdom']);
    await tester.pump();
    expect(find.text('Linking your channels…'), findsOneWidget);
    expect(find.text('United Kingdom'), findsOneWidget);

    FreeGuideFill.instance.progress.value = const FreeGuideProgress(
        'p', FreeGuideStep.done,
        names: ['United Kingdom'],
        report: FreeGuideReport(
            linked: 12,
            unsure: 3,
            byGuide: {'United Kingdom': 12},
            notLoaded: []));
    await tester.pumpAndSettle();
    expect(find.text('12 channels now have a guide.'), findsOneWidget);
    expect(find.text('United Kingdom: 12'), findsOneWidget);
    expect(find.textContaining('3 more might be a match'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(FreeGuideFill.instance.progress.value, isNull);
    expect(find.text('Add the ticked guides (0)'), findsOneWidget);
  });
}
