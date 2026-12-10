import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/m3u_group.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/parental_pin.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'wide_guide_back_test.dart' show GuideEpg;

/// The groups column with a group locked with the parental PIN (owner,
/// 2026-12-04): listed with a lock, its channels replaced by a notice; OK
/// asks the PIN, then the group opens.
class _LockPlaylist extends PlaylistManager {
  _LockPlaylist(StorageService storage) : super(storage, CatalogDatabase());

  bool opened = false;

  final news = Channel(
      id: 'p::cnn',
      rawId: 'cnn',
      playlistId: 'p',
      name: 'CNN',
      group: 'News',
      url: 'https://example.com/cnn');
  final night = Channel(
      id: 'p::n1',
      rawId: 'n1',
      playlistId: 'p',
      name: 'Night One',
      group: 'Adults',
      url: 'https://example.com/n1');

  bool _locked(String title) => title == 'Adults' && !opened;

  @override
  List<Channel> get channels => [news, night];

  @override
  List<M3uGroup> get tvGroups => [
        M3uGroup(title: 'News', playlistId: 'p', channels: [news]),
        M3uGroup(
            title: 'Adults',
            playlistId: 'p',
            channels: [night],
            isHidden: _locked('Adults')),
      ];

  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      [
        for (final c in [news, night])
          if ((groupTitle == null || c.group == groupTitle) &&
              !_locked(c.group))
            c
      ];

  @override
  bool listsLockedGroup(M3uGroup g) => g.isHidden && _locked(g.title);

  @override
  bool hasGroupLock(String playlistId, String title) => title == 'Adults';

  @override
  bool isGroupLockedNow(String playlistId, String title) => _locked(title);

  @override
  bool isGroupTitleLockedNow(String title) => _locked(title);

  @override
  bool isChannelLocked(Channel c) => _locked(c.group);

  @override
  void openGroupLock(String playlistId, String title) {
    if (title != 'Adults') return;
    opened = true;
    notifyListeners();
  }
}

void main() {
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]));
  });

  testWidgets('a locked group: lock, notice, OK + PIN opens it',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({AppConstants.keyShowClock: false});
    final storage = StorageService();
    await storage.init();
    final pin = ParentalPin(storage);
    await tester.runAsync(() => pin.setPin('1234'));
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    prefs.guideViewMode = 'timeline';
    prefs.guideFullVideo = true;
    final playlist = _LockPlaylist(storage);
    final playback = PlaybackService(storage, playlist);
    final epg = GuideEpg(storage);
    final viewers = ViewerProfileService(storage, playlist, playback);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider.value(value: storage),
          Provider<ParentalPin>.value(value: pin),
          ChangeNotifierProvider.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
          ChangeNotifierProvider.value(value: playback),
          ChangeNotifierProvider<EpgService>.value(value: epg),
          ChangeNotifierProvider.value(value: viewers),
          ChangeNotifierProvider(create: (_) => ArchiveService(storage)),
        ],
        child: MaterialApp(
            navigatorObservers: [appRouteObserver],
            home: const TvHomeScreen())));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 16));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      playback.dispose();
      viewers.dispose();
      playlist.dispose();
      prefs.dispose();
      epg.dispose();
      await tester.pump();
    });

    // Listed, with a closed lock and no count.
    expect(find.text('Adults'), findsOneWidget);
    expect(find.byIcon(Icons.lock), findsOneWidget);

    // Pick it: the PIN pad first.
    Focus.of(tester.element(find.text('Adults'))).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Enter PIN'), findsOneWidget);
    // A wrong PIN keeps it locked.
    for (final k in [
      LogicalKeyboardKey.digit9,
      LogicalKeyboardKey.digit9,
      LogicalKeyboardKey.digit9,
      LogicalKeyboardKey.digit9,
    ]) {
      await tester.sendKeyEvent(k);
      await tester.pump();
    }
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pumpAndSettle();
    expect(playlist.opened, isFalse);
    // Back closes the pad: still locked.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Enter PIN'), findsNothing);
    expect(playlist.opened, isFalse);

    // Again, with the right PIN.
    Focus.of(tester.element(find.text('Adults'))).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    for (final k in [
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
    ]) {
      await tester.sendKeyEvent(k);
      await tester.pump();
    }
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pumpAndSettle();
    expect(playlist.opened, isTrue);
    expect(find.text('Enter PIN'), findsNothing);
    expect(find.byIcon(Icons.lock_open), findsOneWidget);
    expect(find.text('Night One'), findsWidgets,
        reason: 'the group shows its channels once opened');
    expect(find.text('This group is locked with the PIN.'), findsNothing);
  });
}
