import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/m3u_group.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/channel_numbers.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// The Timeline guide with Settings > Your provider's channel numbers
/// (di5cord20, 2026-12-02): the provider's numbers before the channels
/// (5 digits on the owner's Tuliprox), and typed numbers find channels
/// from the Live TV tab.
final _a = Channel(
    id: 'p::a.ca',
    rawId: 'a.ca',
    playlistId: 'p',
    name: 'V Sport UHD',
    group: 'Sports',
    url: 'http://host:80/live/u/pw/21.ts',
    number: 7199);
final _b = Channel(
    id: 'p::b.ca',
    rawId: 'b.ca',
    playlistId: 'p',
    name: 'BBC One London',
    group: 'Sports',
    url: 'http://host:80/live/u/pw/22.ts',
    number: 55910);

class _Playlist extends PlaylistManager {
  _Playlist(StorageService storage) : super(storage, CatalogDatabase());
  @override
  List<Channel> get channels => [_a, _b];
  @override
  List<M3uGroup> get tvGroups =>
      [M3uGroup(title: 'Sports', playlistId: 'p', channels: [_a, _b])];
  final _list = [_a, _b];
  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      _list;
  @override
  bool isPlaylistEnabled(String playlistId) => true;
  @override
  List<Channel> catchupLiveChannels() => const [];
}

class _Epg extends EpgService {
  _Epg(super.storage);
  @override
  List<EpgProgram> getPrograms(String channelId) => const [];
}

class _Platform extends VideoPlayerPlatform {
  @override
  Future<void> init() async {}
  @override
  Widget buildView(int id) => const SizedBox();
  @override
  Future<void> dispose(int id) async {}
}

void main() {
  setUp(() {
    final previousPlatform = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = _Platform();
    addTearDown(() => VideoPlayerPlatform.instance = previousPlatform);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage([null]));
    messenger.setMockMethodCallHandler(
        const MethodChannel('vespertv/stats'), (_) async => null);
    ChannelNumberKeys.instance.debugReset();
    ChannelNumberKeys.instance.install();
  });

  Future<void> pumpHome(WidgetTester tester, {required bool numbers}) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      AppConstants.keyShowClock: false,
    });
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    prefs.guideViewMode = 'timeline';
    prefs.guideFullVideo = false;
    expect(prefs.providerChannelNumbers, isFalse, reason: 'off by default');
    if (numbers) prefs.setProviderChannelNumbers(true);
    final playlist = _Playlist(storage);
    final playback = PlaybackService(storage, playlist);
    final epg = _Epg(storage);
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
            home: const TvHomeScreen())));
    await tester.pumpAndSettle();
    final tabFocus = Focus.of(tester.element(find.text('TV')));
    await tester.tap(find.text('Sports'));
    await tester.pumpAndSettle();
    tabFocus.requestFocus();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 16));
    addTearDown(() async {
      ChannelNumberKeys.instance.debugReset();
      await playback.stop();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 20));
      playback.dispose();
      viewers.dispose();
      playlist.dispose();
      prefs.dispose();
      epg.dispose();
      await tester.pump();
    });
  }

  testWidgets('off (the default): the guide counts its rows', (tester) async {
    await pumpHome(tester, numbers: false);
    expect(find.text('1'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('7199'), findsNothing);
    // The number keys do nothing.
    await tester.sendKeyEvent(LogicalKeyboardKey.digit7);
    expect(ChannelNumberKeys.instance.entry.value, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('on: the provider numbers, and typing finds the channel',
      (tester) async {
    await pumpHome(tester, numbers: true);
    expect(find.text('7199'), findsOneWidget);
    expect(find.text('55910'), findsOneWidget);
    expect(find.text('1'), findsNothing);
    for (final k in [
      LogicalKeyboardKey.digit5,
      LogicalKeyboardKey.digit5,
      LogicalKeyboardKey.digit9,
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit0,
    ]) {
      await tester.sendKeyEvent(k);
    }
    final entry = ChannelNumberKeys.instance.entry.value;
    expect(entry?.digits, '55910');
    expect(entry?.channel?.name, 'BBC One London');
    // Back forgets it (nothing plays in this test).
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(ChannelNumberKeys.instance.entry.value, isNull);
    await tester.pump(const Duration(seconds: 3));
    expect(tester.takeException(), isNull);
  });
}
