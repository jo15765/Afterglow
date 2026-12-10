import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/catchup.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/m3u_group.dart';
import 'package:nox_iptv/screens/tv_home_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/catchup_days.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/route_observer.dart';
import 'package:nox_iptv/utils/time_format.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// The Catch-up group's day button (owner, 2026-12-02): pick a day, then a
/// time; the guide goes there with only the channels whose catch-up reaches
/// it; back to now shows them all again.
Channel _ch(String id, String name, int days) => Channel(
      id: 'p::$id',
      rawId: id,
      playlistId: 'p',
      name: name,
      group: 'News',
      url: 'http://host:80/live/u/pw/$id.ts',
      catchupDays: days,
      catchupKind: days > 0 ? CatchupKind.xc : null,
      streamId: id,
    );

final _week = _ch('week.ca', 'Week channel', 7);
final _two = _ch('two.ca', 'Two-day channel', 2);
final _one = _ch('one.ca', 'One-day channel', 1);
final _plain = _ch('plain.ca', 'Plain channel', 0);
final _all = [_week, _two, _one, _plain];

class _Playlist extends PlaylistManager {
  _Playlist(StorageService storage) : super(storage, CatalogDatabase());
  @override
  List<Channel> get channels => _all;
  @override
  List<M3uGroup> get tvGroups =>
      [M3uGroup(title: 'News', playlistId: 'p', channels: _all)];
  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      _all;
  @override
  bool isPlaylistEnabled(String playlistId) => true;
  @override
  List<Channel> catchupLiveChannels() =>
      _all.where((c) => c.hasCatchup).toList();
}

/// Half-hour programmes from 30 h ago to 6 h ahead.
class _Epg extends EpgService {
  _Epg(super.storage);
  final Map<String, List<EpgProgram>> _rows = {};

  @override
  List<EpgProgram> getPrograms(String channelId) =>
      _rows.putIfAbsent(channelId, () {
        final now = DateTime.now();
        final base = DateTime(now.year, now.month, now.day, now.hour)
            .subtract(const Duration(hours: 30));
        return [
          for (var i = 0; i < 72; i++)
            EpgProgram(
                channelId: channelId,
                title: '$channelId #$i',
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

  Future<void> pumpHome(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({AppConstants.keyShowClock: false});
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    prefs.guideViewMode = 'timeline';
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
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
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
  }

  Future<void> key(WidgetTester tester, LogicalKeyboardKey k) async {
    await tester.sendKeyEvent(k);
    await tester.pumpAndSettle();
  }

  String focusedScope() {
    final primary = FocusManager.instance.primaryFocus!;
    return FocusScope.of(primary.context!).debugLabel ?? '';
  }

  String? focusedLabel() => FocusManager.instance.primaryFocus?.debugLabel;

  Future<void> openCatchupGroup(WidgetTester tester) async {
    await key(tester, LogicalKeyboardKey.arrowRight); // groups column opens
    await tester.tap(find.text('Catch-up'));
    await tester.pumpAndSettle();
  }

  testWidgets('no day button outside the Catch-up group', (tester) async {
    await pumpHome(tester);
    await tester.tap(find.text('News'));
    await tester.pumpAndSettle();
    expect(find.text('Plain channel'), findsWidgets);
    expect(find.byIcon(Icons.calendar_month), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a day, then a time: only the channels reaching it; Back = all',
      (tester) async {
    await pumpHome(tester);
    await openCatchupGroup(tester);
    expect(find.text('Plain channel'), findsNothing);
    for (final name in ['Week channel', 'Two-day channel', 'One-day channel']) {
      expect(find.text(name), findsWidgets, reason: name);
    }
    expect(find.byIcon(Icons.calendar_month), findsOneWidget);
    expect(find.text('Today'), findsOneWidget, reason: 'the day on screen');

    await tester.tap(find.byIcon(Icons.calendar_month));
    await tester.pumpAndSettle();
    expect(find.text('Go to a day'), findsOneWidget);
    final now = DateTime.now();
    final dayLabel = CatchupDays.dayLabel(-3, now);
    expect(find.text('Yesterday'), findsOneWidget);
    // Only the week-long catch-up reaches three days back.
    await tester.tap(find.text(dayLabel));
    await tester.pumpAndSettle();
    expect(find.text('$dayLabel: pick a time'), findsOneWidget);
    final day = CatchupDays.dayStart(-3, now);
    final noon =
        TimeFormat.hm.format(DateTime(day.year, day.month, day.day, 12));
    // The menu opens on this time of day: in the evening 12:00 is scrolled
    // off its top (the tap then landed outside and closed it).
    await tester.ensureVisible(find.text(noon).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text(noon).last);
    await tester.pumpAndSettle();

    expect(find.text('Go to a day'), findsNothing);
    expect(find.text('Week channel'), findsWidgets);
    expect(find.text('Two-day channel'), findsNothing);
    expect(find.text('One-day channel'), findsNothing);
    expect(find.text(dayLabel), findsOneWidget, reason: 'the button says it');
    expect(find.text('Now'), findsOneWidget, reason: 'the past window');
    expect(focusedScope(), 'timeline-grid',
        reason: 'the remote lands on the first row at that time');

    // Back: to now, every catch-up channel again.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Now'), findsNothing);
    expect(find.text('Two-day channel'), findsWidgets);
    expect(find.text('One-day channel'), findsWidgets);
    expect(find.text('Today'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Back in the time menu goes back to the days', (tester) async {
    await pumpHome(tester);
    await openCatchupGroup(tester);
    await tester.tap(find.byIcon(Icons.calendar_month));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yesterday'));
    await tester.pumpAndSettle();
    expect(find.text('Yesterday: pick a time'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Yesterday: pick a time'), findsNothing);
    expect(find.text('Go to a day'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Go to a day'), findsNothing);
    // Nothing moved.
    expect(find.text('Now'), findsNothing);
    expect(find.text('One-day channel'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('remote: Up = search, Right = day button, OK = the days',
      (tester) async {
    await pumpHome(tester);
    await openCatchupGroup(tester);
    if (focusedScope() != 'timeline-grid') {
      await key(tester, LogicalKeyboardKey.arrowRight);
    }
    expect(focusedScope(), 'timeline-grid');
    await key(tester, LogicalKeyboardKey.arrowUp);
    expect(focusedLabel(), 'timeline-filter-button');
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedLabel(), 'catchup-day');
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedLabel(), 'catchup-day', reason: 'nothing further right');
    await key(tester, LogicalKeyboardKey.arrowLeft);
    expect(focusedLabel(), 'timeline-filter-button');
    await key(tester, LogicalKeyboardKey.arrowRight);
    await key(tester, LogicalKeyboardKey.enter);
    expect(find.text('Go to a day'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Go to a day'), findsNothing);
    expect(focusedLabel(), 'catchup-day');
    await key(tester, LogicalKeyboardKey.arrowDown);
    expect(focusedScope(), 'timeline-grid');
    expect(tester.takeException(), isNull);
  });
}
