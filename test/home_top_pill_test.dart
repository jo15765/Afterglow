import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/home_rows.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/widgets/profile_card.dart';
import 'package:nox_iptv/widgets/tv_top_pill.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'native_live_zap_test.dart' show ZapStorage;
import 'wide_guide_back_test.dart' show GuidePlaylist;

/// Main tabs = Top pill (owner, 2026-11-29): Home (a page over the TV home)
/// shows the same pill on top; Up from the profiles reaches it, Down comes
/// back, its slots act.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final fromRoot in [false, true]) {
    testWidgets(
        'Home with the top pill${fromRoot ? ' (from the TV home: Home opened '
            'without one, Startup > Open on = Home)' : ''}: Up reaches it, Down '
        'comes back', (tester) async {
      addTearDown(() => HomeScreen.rootPill.value = null);
      SharedPreferences.setMockInitialValues({});
      final taps = <String>[];
      final storage = ZapStorage();
      await storage.init();
      await storage.setHomeRows([
        for (final kind in HomeRowKind.values)
          kind == HomeRowKind.recentChannels ? kind.id : '-${kind.id}',
      ]);
      final playlist = GuidePlaylist(storage);
      final playback = PlaybackService(storage, playlist);
      final prefs = AppPreferences(storage);
      await prefs.init();
      final viewers = ViewerProfileService(storage, playlist, playback);
      final epg = EpgService(storage);
      final archive = ArchiveService(storage);
      await playback.recordWatched(playlist.live);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMessageHandler(
              'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
              (_) async => const StandardMessageCodec().encodeMessage([null]));
      TopPillSpec pill() => TopPillSpec(
          items: (_) => [
                TvPillItem(
                    id: 'Home',
                    icon: Icons.home,
                    label: 'Home',
                    selected: true,
                    onTap: (_) {}),
                TvPillItem(
                    id: 'TV',
                    icon: Icons.live_tv,
                    label: 'TV',
                    onTap: (_) => taps.add('TV')),
              ]);
      // The TV home registers its pill for a Home built without one.
      if (fromRoot) HomeScreen.rootPill.value = pill;
      await tester.pumpWidget(MultiProvider(
          providers: [
            Provider<StorageService>.value(value: storage),
            ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
            ChangeNotifierProvider<PlaybackService>.value(value: playback),
            ChangeNotifierProvider<AppPreferences>.value(value: prefs),
            ChangeNotifierProvider<ViewerProfileService>.value(value: viewers),
            ChangeNotifierProvider<EpgService>.value(value: epg),
            ChangeNotifierProvider<ArchiveService>.value(value: archive),
          ],
          child: MaterialApp(
              home: Builder(
                  builder: (context) => Scaffold(
                      body: TextButton(
                          onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                  builder: (_) => fromRoot
                                      ? const HomeScreen()
                                      : HomeScreen(topPill: pill()))),
                          child: const Text('Open Home')))))));
      await tester.tap(find.text('Open Home'));
      await tester.pumpAndSettle();

      expect(find.byType(TvTopPill), findsOneWidget);
      bool onProfile() =>
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<ProfileCard>() !=
          null;
      bool inPill() =>
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<TvTopPill>() !=
          null;

      // Rows -> profiles -> the pill (on Home's slot, the selected one).
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(onProfile(), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(inPill(), isTrue);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'top-pill-Home');

      // Right along the pill, OK acts; Down back to the profiles.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'top-pill-TV');
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(taps, ['TV']);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(onProfile(), isTrue);
      if (fromRoot) {
        // The TV home went (a profile switch remounts it): its pill goes too.
        HomeScreen.rootPill.value = null;
        await tester.pumpAndSettle();
        expect(find.byType(TvTopPill), findsNothing);
      }
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      viewers.dispose();
      playback.dispose();
      playlist.dispose();
      epg.dispose();
      archive.dispose();
      prefs.dispose();
    });
  }
}
