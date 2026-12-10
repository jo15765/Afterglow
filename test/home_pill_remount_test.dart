import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/home_screen.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/epg_service.dart';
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

/// Main tabs = Top pill: Home (a page over the TV home) shows the TV home's
/// pill. A profile switch on Home remounts the TV home under it (main.dart
/// keys it by viewer): Home's pill came from the disposed one and Home's
/// next build called it (an error box in release builds). Home asks the TV
/// home that is mounted (HomeScreen.rootPill) instead.
void main() {
  testWidgets(
      'top pill: Home survives the TV home remounting under it and its pill '
      'acts through the new one', (tester) async {
    addTearDown(() => HomeScreen.rootPill.value = null);
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({AppConstants.keyShowClock: false});
    final storage = ZapStorage();
    await storage.init();
    await storage
        .setHomeRows([for (final kind in HomeRowKind.values) '-${kind.id}']);
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    prefs.setMainTabs('pill');
    final playlist = GuidePlaylist(storage);
    final playback = PlaybackService(storage, playlist);
    final epg = GuideEpg(storage);
    final viewers = ViewerProfileService(storage, playlist, playback);
    final archive = ArchiveService(storage);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
    final viewerKey = ValueNotifier<int>(0);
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
            home: ValueListenableBuilder<int>(
                valueListenable: viewerKey,
                builder: (_, n, __) =>
                    TvHomeScreen(key: ValueKey('viewer$n'))))));
    await tester.pumpAndSettle();

    // The TV home's pill > Home.
    await tester.tap(find.byKey(const ValueKey('top-pill-Home')));
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
    Finder homePill() => find.descendant(
        of: find.byType(HomeScreen), matching: find.byType(TvTopPill));
    expect(homePill(), findsOneWidget);

    // A profile switch: the TV home under Home is a new one.
    viewerKey.value++;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(homePill(), findsOneWidget);
    // Home builds again (as the profile switch's own setState does): still
    // the pill, no error.
    prefs.setMainTabs('pill');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(homePill(), findsOneWidget);

    // Home's pill has On Demand but never its sub-pill (Home isn't one of
    // its choices).
    expect(
        find.descendant(
            of: find.byType(HomeScreen),
            matching: find.byKey(const ValueKey('top-pill-ondemand'))),
        findsOneWidget);
    expect(find.byKey(const ValueKey('top-sub-pill-ondemand:Movies')), findsNothing);
    // Its On Demand slot (Movies by default) leaves Home through the new
    // TV home.
    await tester.tap(find.descendant(
        of: find.byType(HomeScreen),
        matching: find.byKey(const ValueKey('top-pill-ondemand'))));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(HomeScreen), findsNothing);

    await tester.pump(const Duration(seconds: 20));
    await tester.pumpWidget(const SizedBox());
    viewers.dispose();
    playback.dispose();
    playlist.dispose();
    prefs.dispose();
    epg.dispose();
    archive.dispose();
    viewerKey.dispose();
    await tester.pump();
  });
}
