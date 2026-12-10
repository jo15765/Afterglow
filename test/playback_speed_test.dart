import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/catchup.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playback_speed.dart';
import 'package:nox_iptv/widgets/speed_picker.dart';
import 'package:nox_iptv/widgets/top_notice_overlay.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'catchup_back_to_now_test.dart' show CuPlaylist, CuStorage, FakePlayer;

/// Playback speed for what isn't live (Jfrsn, Discord 2026-12-07).

class _Player extends FakePlayer {
  _Player(super.url, super.log);

  @override
  Future<void> setPlaybackSpeed(double speed) async =>
      value = value.copyWith(playbackSpeed: speed);
}

Channel _channel(String raw, {String group = 'G', bool onDemand = false}) =>
    Channel(
        id: 'p::$raw',
        rawId: raw,
        playlistId: 'p',
        name: raw,
        group: group,
        url: 'http://host/$raw',
        onDemand: onDemand);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final speed = PlaybackSpeed.instance;
  setUp(speed.reset);

  group('rules', () {
    final movie = _channel('xt_vod_1');
    final episode1 = _channel('xt_ep_1', group: 'Show');
    final episode2 = _channel('xt_ep_2', group: 'Show');
    final live = _channel('tsn1');

    test('offered for everything but live', () {
      for (final c in [
        movie,
        episode1,
        _channel('rec_7'),
        _channel('cu_tsn1_20261207', group: 'Sports'),
        _channel('arc_ep_src_9'),
        _channel('dsprec_3', onDemand: true),
      ]) {
        expect(PlaybackSpeed.offeredFor(c), isTrue, reason: c.rawId);
      }
      expect(PlaybackSpeed.offeredFor(live), isFalse);
      expect(PlaybackSpeed.offeredFor(_channel('hublive_1')), isFalse);
      speed.pick(live, 2);
      expect(speed.speedFor(live), 1);
    });

    test('a new title starts at 1x, a show\'s next episode keeps it', () {
      speed.playing(movie);
      speed.pick(movie, 2);
      expect(speed.playing(_channel('xt_vod_2')), 1);

      speed.playing(episode1);
      speed.pick(episode1, 1.5);
      expect(speed.playing(episode2), 1.5);
      expect(speed.playing(_channel('xt_ep_9', group: 'Other show')), 1);
    });

    test('an M3U show goes by the Up Next queue', () {
      final a = _channel('ch_1', onDemand: true);
      final b = _channel('ch_2', onDemand: true);
      speed.playing(a, queue: [a, b]);
      speed.pick(a, 1.25);
      expect(speed.playing(b, queue: [a, b]), 1.25);
      expect(speed.playing(movie, queue: [a, b]), 1);
    });

    test('live in between, or leaving a movie, goes back to 1x', () {
      speed.pick(episode1, 3);
      expect(speed.playing(live), 1);
      expect(speed.playing(episode2), 1);

      speed.pick(movie, 2);
      speed.closed();
      expect(speed.playing(movie), 1);

      // Back to the show's page, then the next episode.
      speed.pick(episode1, 2);
      speed.closed();
      expect(speed.playing(episode2), 2);
    });

    test('labels', () {
      expect([for (final s in PlaybackSpeed.choices) PlaybackSpeed.label(s)],
          ['0.75x', '1x', '1.25x', '1.5x', '2x', '3x']);
    });
  });

  group('player', () {
    final now = DateTime.utc(2026, 12, 7, 22);
    final live = Channel(
      id: 'p::tsn1',
      rawId: 'tsn1',
      playlistId: 'p',
      name: 'TSN 1',
      group: 'Sports',
      url: 'http://host:80/live/u/pw/11.ts',
      catchupDays: 2,
      catchupKind: CatchupKind.xc,
      streamId: '11',
    );

    late PlaybackService playback;
    late CuPlaylist playlist;
    late List<_Player> players;
    Map<Object?, Object?>? stats;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final storage = CuStorage();
      await storage.init();
      playlist = CuPlaylist(storage);
      players = [];
      stats = null;
      playback = PlaybackService(storage, playlist)
        ..clock = (() => now)
        ..statsOf = ((_) async => stats)
        ..createController =
            (url, {closedCaptionFile, httpHeaders = const {}}) {
          final p = _Player(url, []);
          players.add(p);
          return p;
        };
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async => const StandardMessageCodec().encodeMessage([null]));
      messenger.setMockMethodCallHandler(
          const MethodChannel('vespertv/stats'), (_) async => null);
    });

    tearDown(() {
      playback.dispose();
      playlist.dispose();
      TopNotice.current.value = null;
    });

    void playerTest(String name, Future<void> Function(WidgetTester) body) =>
        testWidgets(name, (tester) async {
          await body(tester);
          await playback.stop();
          await tester.pump(const Duration(seconds: 20));
        });

    Future<void> play(WidgetTester tester, Future<void> started) async {
      await started;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
    }

    double playerSpeed() => players.last.value.playbackSpeed;

    playerTest('the next episode opens at the same speed, a movie at 1x',
        (tester) async {
      final episodes = [
        _channel('xt_ep_1', group: 'Show'),
        _channel('xt_ep_2', group: 'Show'),
      ];
      playback.setUpNextQueue(episodes);
      await play(tester, playback.play(episodes[0]));
      expect(playerSpeed(), 1);
      await playback.setSpeed(1.5);
      expect(playerSpeed(), 1.5);

      await play(tester, playback.play(episodes[1]));
      expect(players, hasLength(2));
      expect(playerSpeed(), 1.5);
      expect(playback.speed, 1.5);

      await play(tester, playback.play(_channel('xt_vod_1')));
      expect(playerSpeed(), 1);
      expect(playback.speed, 1);
    });

    playerTest('catch-up keeps it through a skip; LIVE is 1x', (tester) async {
      await play(
          tester, playback.playCatchup(live, DateTime.utc(2026, 12, 7, 18)));
      await playback.setSpeed(2);
      // A far skip is a new request.
      await play(
          tester, playback.playCatchup(live, DateTime.utc(2026, 12, 7, 19)));
      expect(playerSpeed(), 2);

      await play(tester, playback.backToLive());
      expect(playback.currentChannel!.isLive, isTrue);
      expect(playerSpeed(), 1);
      expect(playback.speed, 1);
      await playback.setSpeed(2);
      expect(playerSpeed(), 1);

      // And the catch-up after it starts at 1x again.
      await play(
          tester, playback.playCatchup(live, DateTime.utc(2026, 12, 7, 18)));
      expect(playerSpeed(), 1);
    });

    playerTest('a player that keeps playing at 1x gives the speed up',
        (tester) async {
      await play(tester, playback.play(_channel('xt_vod_1')));
      await playback.setSpeed(2);
      // Surround passthrough: the player reports 1x.
      stats = {'speed': 1.0, 'dropped': 0, 'rendered': 100};
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(playback.speed, 1);
      expect(playerSpeed(), 1);
      expect(TopNotice.current.value?.text, startsWith('Surround passthrough'));
    });

    playerTest('a player that follows keeps the speed', (tester) async {
      await play(tester, playback.play(_channel('xt_vod_1')));
      await playback.setSpeed(2);
      stats = {'speed': 2.0, 'dropped': 0, 'rendered': 100};
      await tester.pump(const Duration(seconds: 70));
      expect(playback.speed, 2);
      expect(TopNotice.current.value, isNull);
    });
  });

  testWidgets('the picker lists every speed and returns the pick',
      (tester) async {
    double? picked;
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    onPressed: () async =>
                        picked = await showSpeedPicker(context, 1),
                    child: const Text('open'))))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Playback speed'), findsOneWidget);
    for (final s in PlaybackSpeed.choices) {
      expect(find.text(PlaybackSpeed.label(s)), findsOneWidget);
    }
    await tester.tap(find.text('1.5x'));
    await tester.pumpAndSettle();
    expect(picked, 1.5);
  });
}
