
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/catchup.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/live_timeshift.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/utils/scrub_steps.dart';
import 'package:nox_iptv/utils/skip_step.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'catchup_back_to_now_test.dart' show CuStorage, CuPlaylist, FakePlayer;

/// Live pause & rewind (owner + cillfog, Discord 2026-11-25): the native
/// player keeps a rolling copy of a live channel on its one connection;
/// Pause keeps it, the skip buttons jump in it. And the Skip buttons
/// setting (-15/+15, -30/+30) for every skip.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime.utc(2026, 11, 25, 20, 0, 0);
  final plain = Channel(
      id: 'p::plain',
      rawId: 'plain',
      playlistId: 'p',
      name: 'Plain',
      group: 'News',
      url: 'http://host:80/live/u/pw/12.ts');
  final withCatchup = Channel(
    id: 'p::cbc.ca',
    rawId: 'cbc.ca',
    playlistId: 'p',
    name: 'CBC',
    group: 'News',
    url: 'http://host:80/live/u/pw/11.ts',
    catchupDays: 2,
    catchupKind: CatchupKind.xc,
    streamId: '11',
  );

  late PlaybackService playback;
  late CuPlaylist playlist;
  late List<String> log;
  late List<FakePlayer> players;
  late DateTime clockNow;
  late Map<String, Object?> nativeState;
  late bool nativeOn;
  late int queuedMs;
  var rendered = 0;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final storage = CuStorage();
    await storage.init();
    playlist = CuPlaylist(storage);
    log = [];
    players = [];
    clockNow = now;
    nativeOn = true;
    queuedMs = 0;
    nativeState = {
      'on': true,
      'behindMs': 1500,
      'availableMs': 600000,
      'windowMs': 1800000,
    };
    LiveTimeshift.minutes = 30;
    SkipStep.seconds = 10;
    playback = PlaybackService(storage, playlist)
      ..clock = (() => clockNow)
      ..createController = (url, {closedCaptionFile, httpHeaders = const {}}) {
        log.add('open $url');
        final p = FakePlayer(url, log);
        players.add(p);
        return p;
      };
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage([null]));
    messenger.setMockMethodCallHandler(const MethodChannel('vespertv/stats'),
        (call) async {
      log.add('${call.method} ${call.arguments}');
      switch (call.method) {
        case 'setTimeshift':
          return {
            'on': nativeOn,
            if (!nativeOn) 'reason': 'not a single stream (HLS)'
          };
        case 'timeshiftState':
          return nativeState;
        case 'getStats':
          return {'bufferedMs': queuedMs, 'rendered': rendered += 25};
        case 'timeshiftJump':
          final delta = (call.arguments as Map)['deltaMs'] as int;
          final behind = (nativeState['behindMs'] as int) - delta;
          return {
            ...nativeState,
            'behindMs': behind < 0 ? 0 : behind,
          };
      }
      return null;
    });
  });

  tearDown(() {
    playback.dispose();
    playlist.dispose();
    SkipStep.seconds = 10;
  });

  void tsTest(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(name, (tester) async {
        await body(tester);
        await playback.stop();
        await tester.pump(const Duration(seconds: 20));
      });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
  }

  List<String> calls(String method) =>
      log.where((l) => l.startsWith('$method ')).toList();

  tsTest('a live channel arms the copy with the setting\'s minutes',
      (tester) async {
    await playback.play(plain);
    await settle(tester);
    expect(calls('setTimeshift'),
        ['setTimeshift {playerId: 7, on: true, minutes: 30}']);
    await tester.pump(const Duration(seconds: 1));
    expect(playback.timeshift.value?.on, isTrue);
    expect(playback.timeshift.value?.available, const Duration(minutes: 10));
  });

  tsTest('off in Settings: never asked, nothing shown', (tester) async {
    LiveTimeshift.minutes = 0;
    await playback.play(plain);
    await settle(tester);
    await tester.pump(const Duration(seconds: 2));
    expect(calls('setTimeshift'), isEmpty);
    expect(playback.timeshift.value, isNull);
  });

  tsTest('an HLS channel (native says no): nothing shown', (tester) async {
    nativeOn = false;
    await playback.play(plain);
    await settle(tester);
    await tester.pump(const Duration(seconds: 2));
    expect(calls('timeshiftState'), isEmpty);
    expect(playback.timeshift.value, isNull);
  });

  tsTest('catch-up never arms it', (tester) async {
    await playback.playCatchup(
        withCatchup, now.subtract(const Duration(hours: 1)));
    await settle(tester);
    await tester.pump(const Duration(seconds: 2));
    expect(calls('setTimeshift'), isEmpty);
    expect(playback.timeshift.value, isNull);
  });

  tsTest('a long pause on a catch-up channel resumes from the copy',
      (tester) async {
    await playback.play(withCatchup);
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    final player = players.last;
    await playback.togglePlayPause();
    expect(player.value.isPlaying, isFalse);
    // 7 minutes: catch-up before; the copy keeps 30.
    clockNow = now.add(const Duration(minutes: 7));
    await playback.togglePlayPause();
    await settle(tester);
    expect(players.last, same(player));
    expect(player.value.isPlaying, isTrue);
    expect(playback.catchup, isNull);
  });

  tsTest('a pause longer than the copy goes to catch-up as before',
      (tester) async {
    await playback.play(withCatchup);
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    await playback.togglePlayPause();
    clockNow = now.add(const Duration(minutes: 45));
    await playback.togglePlayPause();
    await settle(tester);
    expect(playback.catchup, isNotNull);
  });

  tsTest('skip presses gather into one jump', (tester) async {
    await playback.play(plain);
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    playback.timeshiftNudge(const Duration(seconds: -15));
    await tester.pump(const Duration(milliseconds: 200));
    playback.timeshiftNudge(const Duration(seconds: -15));
    await tester.pump(const Duration(milliseconds: 200));
    // Where it will land: 30 s behind the viewer's live (the channel's own
    // 1.5 s delay is live).
    expect(playback.timeshiftTarget.value, const Duration(seconds: 30));
    expect(calls('timeshiftJump'), isEmpty);
    await tester.pump(const Duration(milliseconds: 800));
    expect(calls('timeshiftJump'),
        ['timeshiftJump {playerId: 7, deltaMs: -30000}']);
    expect(playback.timeshiftTarget.value, isNull);
    expect(
        playback.timeshift.value?.behind, const Duration(milliseconds: 31500));
  });

  tsTest('never further back than the copy on a channel without catch-up',
      (tester) async {
    await playback.play(plain);
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    playback.timeshiftNudge(const Duration(minutes: -20));
    // The 10 minutes kept, less the channel's own 1.5 s delay.
    expect(playback.timeshiftTarget.value,
        const Duration(minutes: 10) - const Duration(milliseconds: 1500));
    await tester.pump(const Duration(seconds: 1));
    expect(calls('timeshiftJump').single, contains('deltaMs: -598500'));
  });

  tsTest('past the copy on a catch-up channel: catch-up from then',
      (tester) async {
    await playback.play(withCatchup);
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    playback.timeshiftNudge(const Duration(minutes: -20));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(calls('timeshiftJump'), isEmpty);
    final s = playback.catchup!;
    expect(s.live.id, withCatchup.id);
    expect(s.playhead(s.startOffset),
        now.subtract(const Duration(minutes: 20, milliseconds: 1500)));
  });

  tsTest('ahead to now = live, and LIVE jumps there', (tester) async {
    await playback.play(plain);
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    // The viewer skips back 40 s.
    playback.timeshiftNudge(const Duration(seconds: -40));
    await tester.pump(const Duration(seconds: 1));
    nativeState = {...nativeState, 'behindMs': 41500};
    await tester.pump(const Duration(seconds: 1));
    expect(playback.timeshift.value!.atLive, isFalse);
    log.clear();
    playback.timeshiftNudge(const Duration(seconds: 60));
    expect(playback.timeshiftTarget.value, Duration.zero);
    await tester.pump(const Duration(seconds: 1));
    // The channel's own delay (1.5 s) is under 3 s: the copy's live edge.
    expect(calls('timeshiftJump').single, contains('deltaMs: 86400000'));
    // Landed 1 s behind the newest part (the fake copy forgets jumps).
    nativeState = {...nativeState, 'behindMs': 1000};
    await tester.pump(const Duration(seconds: 1));
    expect(playback.timeshift.value!.atLive, isTrue);
    playback.timeshiftNudge(const Duration(seconds: -40));
    await tester.pump(const Duration(seconds: 1));
    nativeState = {...nativeState, 'behindMs': 41000};
    await tester.pump(const Duration(seconds: 1));
    log.clear();
    await playback.timeshiftToLive();
    expect(calls('timeshiftJump').single, contains('deltaMs: 86400000'));
  });

  group('the channel\'s own delay is live (owner, 2026-12-07)', () {
    // "even if I don't go backward ... I see the live golden tag ... We want
    // to hit live to go live, but now we lose the buffer" (Live buffer off).
    tsTest('a provider\'s start-up burst: no LIVE without a pause or a skip',
        (tester) async {
      nativeState = {...nativeState, 'behindMs': 12000};
      await playback.play(plain);
      await settle(tester);
      for (final ms in [12000, 9000, 13000, 10500, 14000]) {
        nativeState = {...nativeState, 'behindMs': ms};
        await tester.pump(const Duration(seconds: 1));
        expect(playback.timeshift.value!.atLive, isTrue, reason: '$ms ms');
      }
      expect(playback.timeshift.value!.ownDelay, const Duration(seconds: 14));
      expect(playback.timeshift.value!.away, Duration.zero);
    });

    tsTest('a pause: behind its own live; LIVE lands back at that delay',
        (tester) async {
      nativeState = {...nativeState, 'behindMs': 12000};
      await playback.play(plain);
      await settle(tester);
      await tester.pump(const Duration(seconds: 3));
      await playback.togglePlayPause();
      nativeState = {...nativeState, 'behindMs': 40000};
      await tester.pump(const Duration(seconds: 2));
      expect(playback.timeshift.value!.atLive, isFalse);
      expect(playback.timeshift.value!.away, const Duration(seconds: 28));
      expect(playback.timeshift.value!.ownDelay, const Duration(seconds: 12),
          reason: 'the delay stays as it was before the pause');
      await playback.togglePlayPause();
      await tester.pump(const Duration(seconds: 1));
      expect(playback.timeshift.value!.atLive, isFalse);
      log.clear();
      await playback.timeshiftToLive();
      // 28 s ahead: 12 s behind the newest part again, the cushion kept.
      expect(calls('timeshiftJump').single, contains('deltaMs: 28000'));
      expect(playback.timeshift.value!.atLive, isTrue);
      expect(playback.timeshift.value!.ownDelay, const Duration(seconds: 12));
    });

    tsTest('a small skip back still shows LIVE, until LIVE', (tester) async {
      // Owner: "Live now should only appear when we purposely hit
      // rewind/-10/seek backward": however small.
      nativeState = {...nativeState, 'behindMs': 12000};
      await playback.play(plain);
      await settle(tester);
      await tester.pump(const Duration(seconds: 3));
      playback.timeshiftNudge(const Duration(seconds: -5));
      await tester.pump(const Duration(seconds: 1));
      nativeState = {...nativeState, 'behindMs': 17000};
      await tester.pump(const Duration(seconds: 3));
      expect(playback.timeshift.value!.atLive, isFalse);
      expect(playback.timeshift.value!.away, const Duration(seconds: 5));
      log.clear();
      await playback.timeshiftToLive();
      expect(calls('timeshiftJump').single, contains('deltaMs: 5000'));
      expect(playback.timeshift.value!.atLive, isTrue);
    });

    tsTest('a short pause joins the channel\'s own delay', (tester) async {
      nativeState = {...nativeState, 'behindMs': 12000};
      await playback.play(plain);
      await settle(tester);
      await tester.pump(const Duration(seconds: 3));
      await playback.togglePlayPause();
      nativeState = {...nativeState, 'behindMs': 15000};
      await tester.pump(const Duration(seconds: 1));
      await playback.togglePlayPause();
      await tester.pump(const Duration(seconds: 2));
      expect(playback.timeshift.value!.atLive, isTrue);
      expect(playback.timeshift.value!.ownDelay, const Duration(seconds: 15));
    });

    tsTest(
        'a delay piled up past ${PlaybackService.ownDelayMax.inSeconds} s: '
        'LIVE keeps that much', (tester) async {
      nativeState = {...nativeState, 'behindMs': 40000};
      await playback.play(plain);
      await settle(tester);
      await tester.pump(const Duration(seconds: 3));
      expect(playback.timeshift.value!.atLive, isTrue);
      playback.timeshiftNudge(const Duration(seconds: -30));
      await tester.pump(const Duration(seconds: 1));
      nativeState = {...nativeState, 'behindMs': 70000};
      await tester.pump(const Duration(seconds: 1));
      log.clear();
      await playback.timeshiftToLive();
      expect(calls('timeshiftJump').single, contains('deltaMs: 55000'));
    });
  });

  group('a server switched the source (owner, Homatics 1091: 26.7 s)', () {
    setUp(() => PlaybackService.debugSourceSwitchAnywhere = true);
    tearDown(() => PlaybackService.debugSourceSwitchAnywhere = false);

    Future<bool>? watched;

    Future<void> switchWith(WidgetTester tester,
        {required int queued,
        required int behind,
        void Function()? onPicture}) async {
      // The watch times its steps: the service's clock follows the test's
      // simulated time here.
      final t0 = tester.binding.clock.now();
      playback.clock =
          () => clockNow.add(tester.binding.clock.now().difference(t0));
      await playback.play(plain);
      await settle(tester);
      await tester.pump(const Duration(seconds: 1));
      queuedMs = queued;
      nativeState = {...nativeState, 'behindMs': behind};
      // The once-a-second poll reads it before the switch.
      await tester.pump(const Duration(milliseconds: 1100));
      log.clear();
      watched = playback.watchSourceSwitch(onPicture: onPicture);
      unawaited(watched);
      await tester.pump(const Duration(seconds: 2));
    }

    // Owner's video (Homatics 1095): the new picture was on screen ~2 s
    // before "Source changed to ..." replaced "Changing source to ...".
    tsTest('"Source changed" comes with the first new frames, before landed',
        (tester) async {
      var told = 0;
      var landed = false;
      await switchWith(tester,
          queued: 26000, behind: 27000, onPicture: () => told++);
      unawaited(watched!.then((v) => landed = v));
      expect(calls('timeshiftJump').single, contains('deltaMs: 86400000'));
      // The jump comes 1.5 s after the switch; the first poll after it sees
      // the new frames moving.
      expect(told, 1, reason: 'said with the first new frames');
      expect(landed, isFalse, reason: 'the watch still guards the picture');
      await tester.pump(const Duration(seconds: 3));
      expect(landed, isTrue);
      expect(told, 1, reason: 'said once');
    });

    tsTest('no skip: said when the queue has played out, once', (tester) async {
      var told = 0;
      await switchWith(tester,
          queued: 2000, behind: 3000, onPicture: () => told++);
      expect(calls('timeshiftJump'), isEmpty);
      await tester.pump(const Duration(seconds: 4));
      expect(told, 1);
    });

    tsTest('26 s of the old source queued: jumps to the new one in the copy',
        (tester) async {
      await switchWith(tester, queued: 26000, behind: 27000);
      expect(calls('timeshiftJump').single, contains('deltaMs: 86400000'));
    });

    tsTest(
        'the burst of the new source landing in the copy after the switch is '
        'not "behind on purpose"', (tester) async {
      await switchWith(tester, queued: 30000, behind: 31000);
      // The new source's burst arrives: a fresh state now reads 49 s.
      nativeState = {...nativeState, 'behindMs': 49000};
      await tester.pump(const Duration(seconds: 2));
      expect(calls('timeshiftJump').single, contains('deltaMs: 86400000'));
    });

    tsTest('behind on purpose (paused / rewound): keeps the place',
        (tester) async {
      await switchWith(tester, queued: 26000, behind: 120000);
      expect(calls('timeshiftJump'), isEmpty);
    });

    tsTest('a short queue: nothing to skip', (tester) async {
      await switchWith(tester, queued: 2000, behind: 3000);
      expect(calls('timeshiftJump'), isEmpty);
    });

    tsTest('no copy (Pause & rewind off): the old source plays out',
        (tester) async {
      LiveTimeshift.minutes = 0;
      await switchWith(tester, queued: 26000, behind: 27000);
      expect(calls('timeshiftJump'), isEmpty);
    });
  });

  test('state from the native map, labels', () {
    final s = TimeshiftState.fromMap(const {
      'on': true,
      'behindMs': 83000,
      'availableMs': 1200000,
      'memory': true
    });
    expect(s.behind, const Duration(seconds: 83));
    expect(s.atLive, isFalse);
    expect(s.memoryOnly, isTrue);
    expect(TimeshiftState.fromMap(const {'on': true, 'behindMs': 2500}).atLive,
        isTrue);
    expect(LiveTimeshift.behindLabel(const Duration(seconds: 83)), '−1:23');
    expect(LiveTimeshift.behindLabel(const Duration(minutes: 61, seconds: 5)),
        '−1:01:05');
  });

  group('Skip buttons setting', () {
    test('a tap is the setting; holding never moves less', () {
      var t = DateTime(2026, 11, 25);
      SkipStep.seconds = 30;
      final steps = ScrubSteps(clock: () => t);
      expect(steps.next(repeat: false), const Duration(seconds: 30));
      t = t.add(const Duration(milliseconds: 300));
      expect(steps.next(repeat: true), const Duration(seconds: 30));
      t = t.add(const Duration(milliseconds: 1500));
      expect(steps.next(repeat: true), const Duration(seconds: 30));
      t = t.add(const Duration(milliseconds: 1500));
      expect(steps.next(repeat: true), const Duration(seconds: 60));
      SkipStep.seconds = 15;
      steps.reset();
      t = t.add(const Duration(seconds: 5));
      expect(steps.next(repeat: false), const Duration(seconds: 15));
    });

    test('only the offered values; Material icons where they exist', () {
      SkipStep.seconds = 7;
      expect(SkipStep.seconds, 10);
      expect(SkipStep.builtinIcon(forward: false), Icons.replay_10);
      SkipStep.seconds = 30;
      expect(SkipStep.builtinIcon(forward: true), Icons.forward_30);
      SkipStep.seconds = 15;
      expect(SkipStep.builtinIcon(forward: true), isNull);
    });

    testWidgets('15 s draws its number in the round arrow', (tester) async {
      SkipStep.seconds = 15;
      await tester.pumpWidget(const MaterialApp(
          home: Scaffold(body: SkipIcon(forward: false, size: 28))));
      expect(find.text('15'), findsOneWidget);
      expect(find.byIcon(Icons.replay), findsOneWidget);
    });
  });
}
