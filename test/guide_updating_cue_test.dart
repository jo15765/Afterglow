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
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/widgets/guide_updating_cue.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// Users (2026-12-03): "Have a visual cue that it's still loading" while the
/// guide updates; the owner keeps the current guide on screen (TiviMate
/// blanks it). The Timeline guide's hours line and the live list's video
/// show "Updating TV guide…" during an update, and rows without programmes
/// say "Loading guide…" instead of "No program data available" until it
/// ends.
Channel _channel(String raw, String name) => Channel(
    id: 'p::$raw',
    rawId: raw,
    playlistId: 'p',
    name: name,
    group: 'Sports',
    url: 'http://host:80/live/u/pw/$raw.ts');

final _full = _channel('full.ca', 'Full channel');
final _event = _channel('event.ca', 'Event channel 4K');
final _none = _channel('none.ca', 'No guide channel');

const _noData = 'No program data available';
const _loading = 'Loading guide…';

class _Playlist extends PlaylistManager {
  _Playlist(StorageService storage) : super(storage, CatalogDatabase());
  @override
  List<Channel> get channels => [_full, _event, _none];
  @override
  List<M3uGroup> get tvGroups => [
        M3uGroup(
            title: 'Sports', playlistId: 'p', channels: [_full, _event, _none])
      ];
  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      [_full, _event, _none];
  @override
  bool isPlaylistEnabled(String playlistId) => true;
  @override
  List<Channel> catchupLiveChannels() => const [];
}

/// Half-hour programmes around the clock on the full channel, one game on
/// the event channel (holes around it), nothing on the last one.
class _Epg extends EpgService {
  _Epg(super.storage);
  final Map<String, List<EpgProgram>> _rows = {};

  /// An update running (on guide [guide] of [guides]) or not, as
  /// `_refreshSources` sets it.
  void fakeUpdate({int? guide, int guides = 2}) {
    isLoading = guide != null;
    updating.value = guide == null ? null : (guide: guide, guides: guides);
    notifyListeners();
  }

  @override
  List<EpgProgram> getPrograms(String channelId) =>
      _rows.putIfAbsent(channelId, () {
        final now = DateTime.now();
        final hour = DateTime(now.year, now.month, now.day, now.hour);
        if (channelId == 'none.ca') return const [];
        if (channelId == 'event.ca') {
          return [
            EpgProgram(
                channelId: channelId,
                title: 'The big game',
                start: hour.add(const Duration(hours: 3)),
                stop: hour.add(const Duration(hours: 4))),
          ];
        }
        final base = hour.subtract(const Duration(hours: 6));
        return [
          for (var i = 0; i < 36; i++)
            EpgProgram(
                channelId: channelId,
                title: 'Show #$i',
                start: base.add(Duration(minutes: 30 * i)),
                stop: base.add(Duration(minutes: 30 * (i + 1)))),
        ];
      });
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
  });

  Future<_Epg> pumpHome(WidgetTester tester, {required String view}) async {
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
    prefs.guideViewMode = view;
    prefs.guideFullVideo = false;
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
    return epg;
  }

  /// The cue's text, wherever it is drawn.
  Finder cueText(String text) => find.descendant(
      of: find.byType(GuideUpdatingCue), matching: find.text(text));

  testWidgets(
      'Timeline: the cue shows on the hours line while the guide updates, '
      'rows without data say Loading guide…, then back', (tester) async {
    final epg = await pumpHome(tester, view: 'timeline');
    // Before: no cue, the usual placeholders (the empty row + the event
    // channel's two holes).
    expect(find.text('Updating TV guide…'), findsNothing);
    expect(find.text(_noData), findsNWidgets(3));
    expect(find.text(_loading), findsNothing);

    epg.fakeUpdate(guide: 1);
    await tester.pumpAndSettle();
    expect(cueText('Updating TV guide… 1 of 2'), findsOneWidget);
    expect(find.text(_loading), findsNWidgets(3),
        reason: 'the empty row and the holes around the game');
    expect(find.text(_noData), findsNothing);
    // The guide already loaded stays on screen.
    expect(find.text('The big game'), findsOneWidget);
    expect(find.textContaining('Show #'), findsWidgets);

    // The next guide: the notifier alone moves the cue (no TV screen
    // rebuild needed).
    epg.updating.value = (guide: 2, guides: 2);
    await tester.pump();
    expect(cueText('Updating TV guide… 2 of 2'), findsOneWidget);

    epg.fakeUpdate();
    await tester.pumpAndSettle();
    expect(find.byType(GuideUpdatingCue), findsOneWidget,
        reason: 'mounted, drawing nothing');
    expect(find.textContaining('Updating TV guide'), findsNothing);
    expect(find.text(_noData), findsNWidgets(3));
    expect(find.text(_loading), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('one guide: no count', (tester) async {
    final epg = await pumpHome(tester, view: 'timeline');
    epg.fakeUpdate(guide: 1, guides: 1);
    await tester.pumpAndSettle();
    expect(cueText('Updating TV guide…'), findsOneWidget);
    epg.fakeUpdate();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Live list: the cue over the video beside the list, rows without data '
      'say Loading guide…', (tester) async {
    final epg = await pumpHome(tester, view: 'live');
    // The list reads now / next (none in this fake): every row says so.
    expect(find.text('No program data'), findsNWidgets(3));
    expect(find.textContaining('Updating TV guide'), findsNothing);

    epg.fakeUpdate(guide: 0, guides: 0);
    await tester.pumpAndSettle();
    expect(cueText('Updating TV guide…'), findsOneWidget,
        reason: 'waiting for the live lists: no count yet');
    expect(find.text(_loading), findsNWidgets(3));
    expect(find.text('No program data'), findsNothing);

    epg.fakeUpdate();
    await tester.pumpAndSettle();
    expect(find.textContaining('Updating TV guide'), findsNothing);
    expect(find.text('No program data'), findsNWidgets(3));
    expect(tester.takeException(), isNull);
  });
}
