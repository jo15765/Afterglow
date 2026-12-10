import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/screens/home_screen.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/guide_key.dart';
import 'package:nox_iptv/services/home_rows.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/widgets/tv_top_pill.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'native_live_zap_test.dart' show ZapStorage;
import 'wide_guide_back_test.dart' show GuidePlaylist, GuideEpg;

/// Where the remote lands on the TV home when a page over it closes, with
/// TV its own tab and On Demand (Movies / Series) beside it.
void main() {
  late AppPreferences prefs;
  late NavigatorState navigator;

  Future<void> pumpHome(WidgetTester tester,
      {String tabs = 'pill',
      bool startupCovered = false,
      Size size = const Size(1920, 1080),
      bool clock = false,
      String uiSize = 'normal'}) async {
    addTearDown(() => HomeScreen.rootPill.value = null);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({AppConstants.keyShowClock: clock});
    final storage = ZapStorage();
    await storage.init();
    await storage
        .setHomeRows([for (final kind in HomeRowKind.values) '-${kind.id}']);
    prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    prefs.setMainTabs(tabs);
    prefs.setUiSize(uiSize);
    final playlist = GuidePlaylist(storage);
    final playback = PlaybackService(storage, playlist);
    final epg = GuideEpg(storage);
    final viewers = ViewerProfileService(storage, playlist, playback);
    final archive = ArchiveService(storage);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider<PlaybackService>.value(value: playback),
          ChangeNotifierProvider<EpgService>.value(value: epg),
          ChangeNotifierProvider<ViewerProfileService>.value(value: viewers),
          ChangeNotifierProvider<ArchiveService>.value(value: archive),
        ],
        child: MaterialApp(
            navigatorObservers: [appRouteObserver],
            home: TvHomeScreen(startupBrowseCovered: startupCovered))));
    navigator = tester.state<NavigatorState>(find.byType(Navigator));
    await tester.pumpAndSettle();
    addTearDown(() async {
      await tester.pump(const Duration(seconds: 20));
      await tester.pumpWidget(const SizedBox());
      viewers.dispose();
      playback.dispose();
      playlist.dispose();
      prefs.dispose();
      epg.dispose();
      archive.dispose();
      await tester.pump();
    });
  }

  String? focused() => FocusManager.instance.primaryFocus?.debugLabel;

  /// A tab of the home: its pill slot, or its row in the column.
  Finder tab(String tabs, String id, String label) => tabs == 'pill'
      ? find.byKey(ValueKey('top-pill-$id'))
      : find.text(label).first;

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    // Past the return's Back guard.
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  }

  for (final (id, label) in [
    ('hub', 'Media Hub'),
    ('sports', AppConstants.sportsTabName),
  ]) {
    for (final tabs in ['pill', 'column']) {
      testWidgets('$tabs: Back from $label lands on TV', (tester) async {
        await pumpHome(tester, tabs: tabs);
        // The column draws Sports Trak's name as a widget of its own.
        await tester.tap(tabs == 'column' && id == 'sports'
            ? find.byIcon(Icons.sports_hockey).first
            : tab(tabs, id, label));
        await tester.pump(const Duration(seconds: 1));
        await back(tester);
        expect(focused(), 'tv-tab-TV');
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final tabs in ['pill', 'column']) {
    testWidgets('$tabs: Back from Home (opened on Movies) lands on TV',
        (tester) async {
      await pumpHome(tester, tabs: tabs);
      await tester.tap(tab(tabs, 'ondemand', 'On Demand'));
      await tester.pumpAndSettle();
      await tester.tap(tab(tabs, 'Home', 'Home'));
      await tester.pumpAndSettle();
      expect(find.byType(HomeScreen), findsOneWidget);
      await back(tester);
      expect(find.byType(HomeScreen), findsNothing);
      expect(focused(), 'tv-tab-TV');
      expect(tester.takeException(), isNull);
    });

    testWidgets('$tabs: a page the app opened on (Media Hub) closes onto TV',
        (tester) async {
      await pumpHome(tester, tabs: tabs, startupCovered: true);
      navigator.push(MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('start page'))));
      await tester.pumpAndSettle();
      await back(tester);
      expect(focused(), 'tv-tab-TV');
      expect(tester.takeException(), isNull);
    });

    testWidgets('$tabs: Back after the launch resumed full screen',
        (tester) async {
      await pumpHome(tester, tabs: tabs);
      navigator.push(MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('player'))));
      await tester.pumpAndSettle();
      GuideKey.guideLayoutBehindPlayer();
      await tester.pumpAndSettle();
      await back(tester);
      // The held guide layout gives up after 6 s with nothing playing.
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
      final node = FocusManager.instance.primaryFocus!;
      expect(node is FocusScopeNode, isFalse, reason: '${node.debugLabel}');
      expect(node.context?.mounted, isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  for (final (id, lands) in [
    ('ondemand', 'tv-tab-Movies'),
    ('TV', 'tv-tab-TV'),
  ]) {
    testWidgets("Home's pill > $id: the remote lands on it", (tester) async {
      await pumpHome(tester);
      await tester.tap(find.byKey(const ValueKey('top-pill-Home')));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
          of: find.byType(HomeScreen),
          matching: find.byKey(ValueKey('top-pill-$id'))));
      await tester.pumpAndSettle();
      expect(find.byType(HomeScreen), findsNothing);
      expect(focused(), lands);
      expect(tester.takeException(), isNull);
    });
  }

  // Afterglow TV fork: US English only (FORK.md) — upstream ran this for
  // uk/el, whose long labels sized every slot to fit without scrolling.
  // English labels are shorter and the 12-hour Eastern clock is wider,
  // so the pill may scroll: what must still hold is even slot widths and
  // the pill itself staying on screen.
  for (final code in ['en']) {
    testWidgets('960 x 540, Large, $code: even slots, the clock inside',
        (tester) async {
      await L10n.apply(code);
      addTearDown(() => L10n.apply('en'));
      await pumpHome(tester,
          size: const Size(960, 540), clock: true, uiSize: 'large');
      final pill = tester.getRect(find.byType(TvTopPill));
      final widths = <double>{};
      for (final id in [
        'Home',
        'search',
        'multiview',
        'sports',
        'TV',
        'ondemand',
        'hub',
        'music',
        'more'
      ]) {
        final slot = tester.getRect(find.byKey(ValueKey('top-pill-$id')));
        widths.add(slot.width);
      }
      expect(widths, hasLength(1));
      expect(pill.left, greaterThanOrEqualTo(0));
      expect(pill.right, lessThanOrEqualTo(960));
      expect(tester.takeException(), isNull);
      // The clock's timer ends with the screen.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 31));
    });
  }
}
