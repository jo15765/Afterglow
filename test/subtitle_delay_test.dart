import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/subtitle_delay.dart';
import 'package:nox_iptv/services/subtitle_tracks.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/widgets/subtitle_delay_adjuster.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_hdr/video_player_hdr.dart';

import 'native_live_zap_test.dart' show ZapController, ZapPlaylist, ZapStorage;

Channel _ch(String rawId,
        {String playlist = 'p', String group = '', bool onDemand = false}) =>
    Channel(
        id: '$playlist::$rawId',
        rawId: rawId,
        playlistId: playlist,
        name: rawId,
        group: group,
        url: 'https://example.com/$rawId',
        onDemand: onDemand);

final _movie = _ch('xt_vod_1');
final _otherMovie = _ch('xt_vod_2');
final _episode1 = _ch('xt_ep_11', group: 'The Show');
final _episode2 = _ch('xt_ep_12', group: 'The Show');
final _live = _ch('espn');

/// Subtitle sync (Discord suggestion, owner 2026-12-05): kept per title,
/// 10 s either way, every player.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // PlaybackService.dispose releases the screen wake lock.
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async => const StandardMessageCodec().encodeMessage([null]));

  late StorageService storage;
  final delays = SubtitleDelay.instance;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = ZapStorage();
    await storage.init();
    delays.resetForTesting();
  });

  tearDown(() => delays.resetForTesting());

  group('wording and steps', () {
    test('the label says which way and how far, in seconds', () {
      expect(SubtitleDelay.label(0), 'No delay');
      expect(SubtitleDelay.label(1200), '+1.2 s · subtitles later');
      expect(SubtitleDelay.label(-500), '-0.5 s · subtitles earlier');
      expect(SubtitleDelay.label(10000), '+10.0 s · subtitles later');
      expect(SubtitleDelay.detail(0), isNull);
      expect(SubtitleDelay.detail(-2300), '-2.3 s');
      // Not a whole tenth (another way of setting it): two decimals.
      expect(SubtitleDelay.detail(1050), '+1.05 s');
    });

    test('0.1 s steps, holding speeds up, 10 s either way', () {
      expect(SubtitleDelay.step(0, 1), 100);
      expect(SubtitleDelay.step(0, -1), -100);
      expect(SubtitleDelay.step(9950, 1, by: 500), 10000);
      expect(SubtitleDelay.step(-9900, -1, by: 500), -10000);
      expect([0, 7, 8, 19, 20, 60].map(SubtitleDelay.stepFor),
          [100, 100, 200, 200, 500, 500]);
      var ms = 0;
      var repeats = 0;
      while (ms < SubtitleDelay.maxMs) {
        ms = SubtitleDelay.step(ms, 1, by: SubtitleDelay.stepFor(repeats++));
        expect(ms % 100, 0, reason: 'the label stays on whole tenths');
      }
      expect(repeats, lessThan(40), reason: '10 s in one hold');
    });

    test('a downloaded file\'s offset is the other way round', () {
      expect(SubtitleDelay.captionOffset(1500),
          const Duration(milliseconds: -1500));
      expect(
          SubtitleDelay.captionOffset(-400), const Duration(milliseconds: 400));
    });
  });

  group('title keys', () {
    test('a movie has its own, a show\'s episodes share one', () {
      expect(SubtitleDelay.keyOf(_movie), 'title:p::xt_vod_1');
      expect(
          SubtitleDelay.keyOf(_otherMovie), isNot(SubtitleDelay.keyOf(_movie)));
      expect(SubtitleDelay.keyOf(_episode1), SubtitleDelay.keyOf(_episode2));
      expect(SubtitleDelay.keyOf(_ch('xt_ep_9', group: 'Another Show')),
          isNot(SubtitleDelay.keyOf(_episode1)));
      expect(
          SubtitleDelay.keyOf(
              _ch('arc_ep_tor_tt1:1:2', playlist: 'archive', group: 'Show')),
          SubtitleDelay.keyOf(
              _ch('arc_ep_tor_tt1:1:3', playlist: 'archive', group: 'Show')));
      // An M3U movie (no prefix, a movie by its group).
      expect(SubtitleDelay.keyOf(_ch('m3u7', onDemand: true)), 'title:p::m3u7');
      expect(SubtitleDelay.keyOf(null), isNull);
    });

    test('a live channel has its own, and its catch-up goes with it', () {
      expect(SubtitleDelay.keyOf(_live), 'live:p::espn');
      expect(SubtitleDelay.keyOf(_ch('cu_espn_1733400000')), 'live:p::espn');
      // A copy's own id (Channel.withUniqueIds).
      expect(SubtitleDelay.keyOf(_ch('cu_espn#77_1733400000')),
          SubtitleDelay.keyOf(_ch('espn#77')));
    });

    test('the dialog says what the delay is kept for', () {
      expect(SubtitleDelay.keptFor(_movie), 'Saved for this title.');
      expect(SubtitleDelay.keptFor(_episode1),
          'Saved for every episode of this show.');
      expect(SubtitleDelay.keptFor(_live), 'Saved for this channel.');
    });
  });

  group('kept per title', () {
    test('a title keeps its delay; any other title starts at none', () {
      delays.set(storage, _movie, 1500);
      expect(delays.of(storage, _movie), 1500);
      expect(delays.of(storage, _otherMovie), 0);
      expect(delays.of(storage, _live), 0);
      delays.set(storage, _episode1, -700);
      expect(delays.of(storage, _episode2), -700,
          reason: 'the next episode of the show');
    });

    test('saved for the next start; none forgets the title', () async {
      delays.set(storage, _movie, 1500);
      delays.set(storage, _live, -300);
      await delays.flush();
      delays.resetForTesting();
      expect(delays.of(storage, _movie), 1500);
      expect(delays.of(storage, _live), -300);
      delays.set(storage, _movie, 0);
      await delays.flush();
      expect(storage.getSubtitleDelaysJson(), '{"live:p::espn":-300}');
    });

    test('10 s at most either way', () {
      delays.set(storage, _movie, 60000);
      expect(delays.of(storage, _movie), 10000);
      delays.set(storage, _movie, -60000);
      expect(delays.of(storage, _movie), -10000);
    });

    test('the last 300 titles are kept', () async {
      for (var i = 0; i <= SubtitleDelay.maxTitles; i++) {
        delays.set(storage, _ch('xt_vod_m$i'), 100);
      }
      expect(delays.of(storage, _ch('xt_vod_m0')), 0,
          reason: 'the one changed longest ago went');
      expect(delays.of(storage, _ch('xt_vod_m1')), 100);
      // Changing one again makes it the newest.
      delays.set(storage, _ch('xt_vod_m1'), 200);
      delays.set(storage, _ch('xt_vod_new'), 100);
      expect(delays.of(storage, _ch('xt_vod_m1')), 200);
      expect(delays.of(storage, _ch('xt_vod_m2')), 0);
      await delays.flush();
    });

    test('each profile has its own; a pending save stays with its profile',
        () async {
      delays.set(storage, _movie, 1500);
      await storage.setActiveViewerId('kid');
      // Not flushed yet: reading for the kid saves Main's first.
      expect(delays.of(storage, _movie), 0);
      expect(storage.getSubtitleDelaysJson(viewerId: AppConstants.mainViewerId),
          contains('1500'));
      delays.set(storage, _movie, 300);
      await delays.flush();
      await storage.setActiveViewerId(AppConstants.mainViewerId);
      expect(delays.of(storage, _movie), 1500);
      await storage.setActiveViewerId('kid');
      expect(delays.of(storage, _movie), 300);
    });

    test('players hear which title changed', () {
      final heard = <({String key, int ms})>[];
      void listener() => heard.add(delays.lastChange!);
      delays.addListener(listener);
      addTearDown(() => delays.removeListener(listener));
      delays.set(storage, _episode1, 400);
      delays.set(storage, _episode2, 400); // same show, same delay: nothing
      delays.set(storage, _live, -100);
      expect(heard, [
        (key: SubtitleDelay.keyOf(_episode1)!, ms: 400),
        (key: 'live:p::espn', ms: -100),
      ]);
    });

    test('never transferred or synced; a backup keeps it', () async {
      delays.set(storage, _movie, 1500);
      await delays.flush();
      await storage.setActiveViewerId('kid');
      delays.set(storage, _movie, 300);
      await delays.flush();
      const kidKey =
          '${AppConstants.keySubtitleDelays}${AppConstants.viewerKeySuffix}kid';
      final transfer = storage.exportForTransfer();
      final sync = storage.exportForSync();
      final backup = storage.exportForBackup();
      for (final key in [AppConstants.keySubtitleDelays, kidKey]) {
        expect(transfer.containsKey(key), isFalse, reason: key);
        expect(sync.containsKey(key), isFalse, reason: key);
        expect(backup.containsKey(key), isTrue, reason: key);
      }
    });
  });

  group('players', () {
    test('picking a track, a file or Off tells the Subtitle sync tile',
        () async {
      const channel = MethodChannel('vespertv/subtitles');
      var fail = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
        if (fail) throw PlatformException(code: 'no_player');
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        SubtitleTracks.trackOn.value = const {};
        SubtitleTracks.externalFor.value = null;
      });
      const french = SubtitleTrack(group: 2, track: 0, language: 'fr');
      expect(SubtitleTracks.showsSubtitles(7), isFalse);
      await SubtitleTracks.select(7, french);
      expect(SubtitleTracks.showsSubtitles(7), isTrue);
      expect(SubtitleTracks.showsSubtitles(8), isFalse);
      await SubtitleTracks.select(7, null);
      expect(SubtitleTracks.showsSubtitles(7), isFalse);
      // The player is gone: nothing changes.
      fail = true;
      await expectLater(SubtitleTracks.select(9, french), throwsException);
      expect(SubtitleTracks.showsSubtitles(9), isFalse);
      // A downloaded file.
      SubtitleTracks.externalFor.value = 8;
      expect(SubtitleTracks.showsSubtitles(8), isTrue);
    });

    test('a downloaded subtitle file follows the delay the right way round',
        () async {
      final controller = VideoPlayerHdrController.networkUrl(
          Uri.parse('https://example.com/movie.mkv'));
      addTearDown(controller.dispose);
      await controller.setClosedCaptionFile(Future.value(
          SubRipCaptionFile('1\n00:00:07,000 --> 00:00:09,000\nA\n\n'
              '2\n00:00:10,000 --> 00:00:11,000\nB\n')));
      // Paused at 10 s (nothing moves the position here).
      controller.value =
          controller.value.copyWith(position: const Duration(seconds: 10));
      SubtitleDelay.applyToCaptions(controller, 0);
      expect(controller.value.caption.text, 'B');
      // Later: at 10 s the line of 8 s still shows.
      SubtitleDelay.applyToCaptions(controller, 2000);
      expect(
          controller.value.captionOffset, const Duration(milliseconds: -2000));
      expect(controller.value.caption.text, 'A');
      // Earlier: at 9.5 s the line of 10.5 s already shows.
      controller.value = controller.value
          .copyWith(position: const Duration(milliseconds: 9500));
      SubtitleDelay.applyToCaptions(controller, -1000);
      expect(controller.value.caption.text, 'B');
      // Why twice: one setCaptionOffset still shows the line of the
      // offset before (video_player_hdr reads it before storing the new).
      SubtitleDelay.applyToCaptions(controller, 0);
      controller.setCaptionOffset(SubtitleDelay.captionOffset(-1000));
      expect(controller.value.caption.text, '',
          reason: 'still the line of 9.5 s (none), not B');
    });

    test(
        'Android: the playing title\'s delay reaches the renderer and the '
        'controller, and follows the dialog', () async {
      final calls = <int>[];
      const channel = MethodChannel('vespertv/subtitles');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'setSubtitleDelay') {
          calls.add((call.arguments as Map)['ms'] as int);
        }
        return null;
      });
      SubtitleTracks.onAndroid = () => true;
      SubtitleTracks.resetDelayForTesting();
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        SubtitleTracks.onAndroid = () => false;
        SubtitleTracks.resetDelayForTesting();
      });
      delays.set(storage, _movie, 1500);
      await delays.flush();
      final playlist = ZapPlaylist(storage);
      final playback = PlaybackService(storage, playlist);
      addTearDown(() {
        playback.dispose();
        playlist.dispose();
      });
      final controller = ZapController();
      playback
        ..currentChannel = _movie
        ..controller = controller;
      // ignore: invalid_use_of_protected_member
      playback.notifyListeners();
      await pumpEventQueue();
      expect(calls, [1500]);
      expect(
          controller.value.captionOffset, const Duration(milliseconds: -1500));

      // The dialog: this title.
      delays.set(storage, _movie, -400);
      await pumpEventQueue();
      expect(calls, [1500, -400]);
      expect(controller.value.captionOffset, const Duration(milliseconds: 400));

      // Another title without one starts at none; a change for the movie
      // no longer reaches this player.
      playback.currentChannel = _otherMovie;
      // ignore: invalid_use_of_protected_member
      playback.notifyListeners();
      await pumpEventQueue();
      expect(calls, [1500, -400, 0]);
      expect(controller.value.captionOffset, Duration.zero);
      delays.set(storage, _movie, 900);
      await pumpEventQueue();
      expect(calls, [1500, -400, 0]);
      await delays.flush();
    });
  });

  group('the dialog', () {
    Future<void> openDialog(WidgetTester tester, Channel channel) async {
      await tester.pumpWidget(Provider<StorageService>.value(
        value: storage,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showSubtitleDelayAdjuster(context, channel),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('Left / Right move the subtitles, holding goes faster',
        (tester) async {
      await openDialog(tester, _movie);
      expect(find.text('Subtitle sync'), findsOneWidget);
      expect(find.text('No delay'), findsOneWidget);
      expect(find.text('Saved for this title.'), findsOneWidget);
      expect(find.text('Reset'), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(find.text('+0.1 s · subtitles later'), findsOneWidget);
      expect(delays.of(storage, _movie), 100, reason: 'applied at once');

      // A hold: the press and 7 repeats move 0.1 s, the next ones 0.2 s.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
      for (var i = 0; i < 10; i++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowLeft);
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      // 100 - 100 (press) - 7 x 100 - 3 x 200 = -1300.
      expect(find.text('-1.3 s · subtitles earlier'), findsOneWidget);

      await tester.tap(find.text('Reset'));
      await tester.pump();
      expect(find.text('No delay'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.add));
      await tester.tap(find.byIcon(Icons.add));
      await tester.pump();
      expect(find.text('+0.2 s · subtitles later'), findsOneWidget);

      // OK closes; the delay is saved then.
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(storage.getSubtitleDelaysJson(), '{"title:p::xt_vod_1":200}');
    });

    testWidgets('a show\'s episodes and a channel say so', (tester) async {
      await openDialog(tester, _episode1);
      expect(
          find.text('Saved for every episode of this show.'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await openDialog(tester, _live);
      expect(find.text('Saved for this channel.'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    });
  });
}
