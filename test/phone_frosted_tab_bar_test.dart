import 'dart:convert';
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/screens/archive_screen.dart';
import 'package:nox_iptv/screens/settings/settings_catalog.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_api_service.dart';
import 'package:nox_iptv/services/archive_cache.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/widgets/phone_pill_bar.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'wide_guide_back_test.dart' show GuideEpg, MovieGuidePlaylist;

/// Settings > Appearance > Look > Frosted tab bar (owner, 2026-12-03, a
/// photo of a music app on an iPhone: "frosted but see through ... both our
/// phone platforms as an option in appearance"): phones only, off by
/// default; on, the bottom tab pills are a clipped BackdropFilter and the
/// page runs on under them with its last row still above the pill.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Finder pillBlur() => find.descendant(
      of: find.byType(PhonePillBar), matching: find.byType(BackdropFilter));
  Rect shellRect(WidgetTester tester) => tester.getRect(find.descendant(
      of: find.byType(PhonePillBar), matching: find.byType(PhonePillShell)));

  group('the setting', () {
    late StorageService storage;
    late AppPreferences prefs;
    late List<SettingsCategory> categories;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      storage = StorageService();
      await storage.init();
      prefs = AppPreferences(storage);
      await prefs.init();
    });

    Future<SettingsToggle?> row(WidgetTester tester, Size size,
        {bool television = false}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      prefs.isTelevision = television;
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
          .where((i) => i.id == 'frosted_tab_bar')
          .firstOrNull;
    }

    testWidgets('a phone has it in Look, off by default', (tester) async {
      final toggle = await row(tester, const Size(390, 844));
      expect(toggle, isNotNull);
      expect(toggle!.value, isFalse);
      expect(prefs.frostedTabBar, isFalse);
      expect(
          categories
              .firstWhere((c) => c.id == 'appearance')
              .sections
              .firstWhere((s) => s.items.contains(toggle))
              .title,
          'Look');
      // On its side too.
      expect(await row(tester, const Size(844, 390)), isNotNull);
      toggle.onChanged(true);
      expect(prefs.frostedTabBar, isTrue);
      expect(storage.getFrostedTabBar(), isTrue);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('an iPhone has it too', (tester) async {
      expect(await row(tester, const Size(390, 844)), isNotNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('never on a TV box, a tablet or a computer', (tester) async {
      expect(
          await row(tester, const Size(1920, 1080), television: true), isNull);
      // A TV box whose screen reads phone-sized (1080p at 3x).
      expect(await row(tester, const Size(640, 360), television: true), isNull);
      expect(await row(tester, const Size(800, 1280)), isNull,
          reason: 'a tablet: its layout has no tab pill');
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        expect(await row(tester, const Size(390, 844)), isNull);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    test('on only where it exists', () {
      prefs.frostedTabBar = true;
      expect(FrostedTabBar.on(prefs), isTrue);
      prefs.isTelevision = true;
      expect(FrostedTabBar.on(prefs), isFalse);
      prefs.isTelevision = false;
      prefs.frostedTabBar = false;
      expect(FrostedTabBar.on(prefs), isFalse);
      expect(FrostedTabBar.on(null), isFalse);
    });
  });

  group('PhonePillLayout', () {
    Widget app(bool frosted, ScrollController scroll) => MaterialApp(
          home: Scaffold(
            body: Column(children: [
              const SizedBox(height: 40),
              Expanded(
                child: PhonePillLayout(
                  frosted: frosted,
                  pill: PhonePillBar(frosted: frosted, items: [
                    PhonePillItem(
                        icon: Icons.home_outlined, label: 'Home', onTap: () {}),
                    PhonePillItem(icon: Icons.tv, label: 'TV', onTap: () {}),
                  ]),
                  body: ListView(controller: scroll, children: [
                    for (var i = 0; i < 30; i++)
                      SizedBox(height: 60, child: Text('Row $i')),
                  ]),
                ),
              ),
            ]),
          ),
        );

    Future<ScrollController> pump(WidgetTester tester, bool frosted,
        [ScrollController? scroll]) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      // An iPhone's home indicator.
      tester.view.padding = const FakeViewPadding(bottom: 34);
      addTearDown(tester.view.reset);
      final controller = scroll ?? ScrollController();
      await tester.pumpWidget(app(frosted, controller));
      await tester.pumpAndSettle();
      return controller;
    }

    testWidgets('frosted: one clipped blur, the page runs on under the pill',
        (tester) async {
      final scroll = await pump(tester, true);
      expect(pillBlur(), findsOneWidget);
      expect(
          tester.widget<BackdropFilter>(pillBlur()).filter,
          ImageFilter.blur(
              sigmaX: PhonePillShell.frostSigma,
              sigmaY: PhonePillShell.frostSigma));
      expect(find.ancestor(of: pillBlur(), matching: find.byType(ClipRRect)),
          findsWidgets);
      expect(
          find.descendant(
              of: find.byType(PhonePillBar),
              matching: find.ancestor(
                  of: pillBlur(), matching: find.byType(RepaintBoundary))),
          findsOneWidget,
          reason: 'its own RepaintBoundary');
      final pill = shellRect(tester);
      // The page reaches the screen's bottom edge, behind the pill.
      expect(tester.getRect(find.byType(ListView)).bottom, 844);
      // The pill stays above the home indicator.
      expect(pill.bottom, 844 - 34 - 8);
      // The last row still scrolls up above the pill.
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pump();
      final last = tester.getRect(find.text('Row 29'));
      expect(last.bottom, lessThanOrEqualTo(pill.top));
      expect(last.bottom, greaterThan(pill.top - 20));
      expect(tester.takeException(), isNull);
    });

    testWidgets('off: no blur, the page ends above the pill', (tester) async {
      final scroll = await pump(tester, false);
      expect(find.byType(BackdropFilter), findsNothing);
      final pill = shellRect(tester);
      expect(tester.getRect(find.byType(ListView)).bottom,
          tester.getRect(find.byType(PhonePillBar)).top);
      expect(pill.bottom, 844 - 34 - 8);
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pump();
      expect(tester.getRect(find.text('Row 29')).bottom,
          lessThanOrEqualTo(pill.top));
    });

    testWidgets('turning it on keeps the page (no remount) and the pill',
        (tester) async {
      final scroll = await pump(tester, false);
      scroll.jumpTo(300);
      await tester.pump();
      final page = tester.element(find.byType(ListView));
      final pill = shellRect(tester);
      await pump(tester, true, scroll);
      expect(tester.element(find.byType(ListView)), same(page));
      expect(scroll.offset, 300);
      expect(shellRect(tester), pill);
      await pump(tester, false, scroll);
      expect(tester.element(find.byType(ListView)), same(page));
      expect(find.byType(BackdropFilter), findsNothing);
    });
  });

  group('Media Hub on a phone', () {
    final source = ArchiveSource(
      manifestUrl: 'https://aio.example/x/manifest.json',
      name: 'AIOMetadata',
      addonId: 'aio',
      listOnly: true,
      catalogs: [
        for (var i = 0; i < 10; i++)
          ArchiveCatalog(
              type: ArchiveType.movie, id: 'c$i', name: 'Catalog $i'),
      ],
    );

    Future<ArchiveService> pumpHub(WidgetTester tester,
        {required bool frosted,
        Size size = const Size(390, 844),
        bool television = false}) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(bottom: 34);
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({
        AppConstants.keyArchiveSources: jsonEncode([source.toJson()]),
      });
      final storage = StorageService();
      await storage.init();
      final api = ArchiveApiService(client: MockClient((request) async {
        final segs = request.url.pathSegments;
        final at = segs.indexOf('catalog');
        if (at < 0) return http.Response('{}', 404);
        final type = segs[at + 1];
        final id = segs[at + 2].split('.json').first;
        return http.Response.bytes(
            utf8.encode(jsonEncode({
              'metas': [
                for (var i = 0; i < 3; i++)
                  {'id': 'tt$type$id$i', 'type': type, 'name': '$type $id $i'}
              ]
            })),
            200);
      }));
      final service = ArchiveService(storage, api: api, cache: _Cache());
      final prefs = AppPreferences(storage);
      await prefs.init();
      prefs.isTelevision = television;
      prefs.setFrostedTabBar(frosted);
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<ArchiveService>.value(value: service),
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
        ],
        child: MaterialApp(
            navigatorObservers: [appRouteObserver],
            theme: ThemeData.dark(),
            home: const ArchiveScreen()),
      ));
      await tester.pumpAndSettle();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        service.dispose();
      });
      return service;
    }

    Finder rowsList() => find.descendant(
        of: find.byType(ArchiveScreen),
        matching: find.byWidgetPredicate(
            (w) => w is ListView && w.scrollDirection == Axis.vertical));

    double bottomPadding(WidgetTester tester) => tester
        .renderObject<RenderSliverPadding>(find
            .descendant(of: rowsList(), matching: find.byType(SliverPadding))
            .first)
        .resolvedPadding!
        .bottom;

    testWidgets('frosted: the rows run under the pill, the last one above it',
        (tester) async {
      await pumpHub(tester, frosted: true);
      expect(pillBlur(), findsOneWidget);
      final pill = shellRect(tester);
      final pillBox = tester.getRect(find.byType(PhonePillBar));
      expect(tester.getRect(rowsList()).bottom, 844);
      // The pill keeps its place over the home indicator.
      expect(pill.bottom, 844 - 34 - 8);
      // Its own 40 px under the last row, above the pill.
      expect(bottomPadding(tester), 40 + (844 - pillBox.top));
      final scroll = tester.widget<ListView>(rowsList()).controller!;
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      final last = find.text('Catalog 9');
      expect(last.hitTestable(), findsOneWidget);
      expect(tester.getRect(last).bottom, lessThan(pill.top));
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('off: no blur, the rows end above the pill', (tester) async {
      await pumpHub(tester, frosted: false);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(tester.getRect(rowsList()).bottom,
          tester.getRect(find.byType(PhonePillBar)).top);
      expect(bottomPadding(tester), 40);
      expect(shellRect(tester).bottom, 844 - 34 - 8);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('a TV box: no pill, no blur, even with it on', (tester) async {
      await pumpHub(tester,
          frosted: true, size: const Size(1280, 720), television: true);
      expect(find.byType(PhonePillBar), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  });

  group('TV home on a phone', () {
    late StorageService storage;
    late AppPreferences prefs;

    setUp(() async {
      SharedPreferences.setMockInitialValues(
          {AppConstants.keyShowClock: false});
      storage = StorageService();
      await storage.init();
      prefs = AppPreferences(storage);
      await prefs.init();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMessageHandler(
              'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
              (_) async => const StandardMessageCodec().encodeMessage([null]));
    });

    tearDown(() => prefs.dispose());

    Future<void> pumpHome(WidgetTester tester,
        {double homeIndicator = 0, bool television = false}) async {
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = FakeViewPadding(bottom: homeIndicator);
      addTearDown(tester.view.reset);
      prefs.isTelevision = television;
      final playlist = MovieGuidePlaylist(storage);
      final playback = PlaybackService(storage, playlist);
      final epg = GuideEpg(storage);
      final viewers = ViewerProfileService(storage, playlist, playback);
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
          navigatorObservers: [appRouteObserver],
          home: const TvHomeScreen(),
        ),
      ));
      await tester.pumpAndSettle();
      // The root's once-per-launch update check starts after four seconds.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    }

    Finder pages() => find.descendant(
        of: find.byType(PhonePillLayout),
        matching: find.byType(IndexedStack),
        skipOffstage: false);

    double inset(WidgetTester tester) => tester
        .widget<PhonePillInset>(
            find.byType(PhonePillInset, skipOffstage: false))
        .height;

    for (final indicator in [0.0, 34.0]) {
      testWidgets(
          'frosted: blur, the pages run under the pill, which keeps its '
          'place (home indicator $indicator)', (tester) async {
        await pumpHome(tester, homeIndicator: indicator);
        expect(find.byType(PhonePillBar), findsOneWidget);
        expect(pillBlur(), findsNothing);
        final pill = shellRect(tester);
        final pagesOff = tester.getRect(pages().first);
        expect(pagesOff.bottom, tester.getRect(find.byType(PhonePillBar)).top);
        expect(inset(tester), 0);
        final page = tester.element(pages().first);

        prefs.setFrostedTabBar(true);
        await tester.pumpAndSettle();
        expect(pillBlur(), findsOneWidget);
        expect(shellRect(tester), pill, reason: 'the pill keeps its place');
        // The screen's 16 px margin, or the home indicator.
        expect(pill.bottom, 900 - (indicator > 16 ? indicator : 16) - 8);
        expect(tester.getRect(pages().first).bottom, 900);
        expect(tester.element(pages().first), same(page),
            reason: 'turning it on never remounts the pages');
        final covered = 900 - tester.getRect(find.byType(PhonePillBar)).top;
        expect(inset(tester), covered);
        // The groups list (its MediaQuery is the screen's own, _uiText)
        // still ends above the pill.
        final groups = find.descendant(
            of: find.byKey(const ValueKey('TV'), skipOffstage: false),
            matching: find.byType(SliverPadding, skipOffstage: false));
        expect(
            tester
                .renderObject<RenderSliverPadding>(groups.first)
                .resolvedPadding!
                .bottom,
            covered);
        expect(tester.takeException(), isNull);

        prefs.setFrostedTabBar(false);
        await tester.pumpAndSettle();
        expect(find.byType(BackdropFilter), findsNothing);
        expect(tester.getRect(pages().first), pagesOff);
        expect(shellRect(tester), pill);
        await tester.pumpWidget(const SizedBox());
      }, variant: TargetPlatformVariant.only(TargetPlatform.android));
    }

    testWidgets('Home: its rows end above the frosted pill', (tester) async {
      prefs.setFrostedTabBar(true);
      await pumpHome(tester);
      await tester.tap(find.text('Home').hitTestable().last);
      await tester.pumpAndSettle();
      final covered = 900 - tester.getRect(find.byType(PhonePillBar)).top;
      // Home's page scroll (not the profiles row).
      final page = tester.widget<SingleChildScrollView>(find.descendant(
          of: find.byType(PhonePillLayout),
          matching: find.byWidgetPredicate((w) =>
              w is SingleChildScrollView &&
              w.scrollDirection == Axis.vertical &&
              w.controller != null)));
      expect(page.padding, EdgeInsets.only(bottom: 40 + covered));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  });
}

class _Cache extends ArchiveCache {
  @override
  Future<List<ArchiveMeta>> read(
          String sourceKey, ArchiveCatalog catalog) async =>
      const [];

  @override
  Future<DateTime?> fetchedAt(String sourceKey, ArchiveCatalog catalog) async =>
      null;

  @override
  Future<void> write(String sourceKey, ArchiveCatalog catalog,
      List<ArchiveMeta> items) async {}
}
