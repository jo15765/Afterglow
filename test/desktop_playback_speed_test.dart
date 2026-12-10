// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/desktop_stream_setup.dart';
import 'package:nox_iptv/services/playback_speed.dart';

/// Playback speed on computers, iPhone and Apple TV (mpv / AetherEngine):
/// what each open asks the engine for (`openDesktopStream`). mpv keeps its
/// `speed` from one file to the next, so every open sets one.
Channel _channel(String raw) => Channel(
    id: 'p::$raw',
    rawId: raw,
    playlistId: 'p',
    name: raw,
    group: 'G',
    url: 'http://host/$raw');

void main() {
  final speed = PlaybackSpeed.instance;
  setUp(speed.reset);

  final movie = _channel('xt_vod_1');
  final other = _channel('xt_vod_2');
  final live = _channel('espn');

  test('the full screen reopens a title at its picked speed', () {
    expect(desktopOpenSpeed(movie, follows: true, live: false), 1.0);
    speed.pick(movie, 2.0);
    // A reconnect / a source switch of the same title.
    expect(desktopOpenSpeed(movie, follows: true, live: false), 2.0);
    // Another title starts at 1x.
    expect(desktopOpenSpeed(other, follows: true, live: false), 1.0);
    expect(speed.speedFor(movie), 1.0);
  });

  test('a picked speed never reaches live, and live ends it', () {
    speed.pick(movie, 2.0);
    expect(desktopOpenSpeed(live, follows: true, live: true), 1.0);
    // The live channel took over: back on the film it starts at 1x.
    expect(desktopOpenSpeed(movie, follows: true, live: false), 1.0);
  });

  test('Multiview, the preview and trailers always play at 1x', () {
    speed.pick(movie, 1.5);
    expect(desktopOpenSpeed(movie, follows: false, live: false), 1.0);
    // ... and leave the full screen's speed alone.
    expect(speed.speedFor(movie), 1.5);
  });

  test('catch-up skips and a show\'s next episode keep the speed', () {
    final at9 = _channel('${Channel.catchupPrefix}espn_1765000000');
    final at10 = _channel('${Channel.catchupPrefix}espn_1765003600');
    speed.pick(at9, 2.0);
    expect(desktopOpenSpeed(at10, follows: true, live: false), 2.0);

    final e1 = _channel('xt_ep_11');
    final e2 = _channel('xt_ep_12');
    speed.pick(e1, 1.25);
    expect(desktopOpenSpeed(e2, follows: true, live: false, queue: [e1, e2]),
        1.25);
  });

  group('AetherEngine never woken by a rate change', () {
    /// A fake engine whose rate change starts it, as AVPlayer's `rate`
    /// does: the case the guard is for.
    late _FakeEngine engine;
    setUp(() => engine = _FakeEngine());
    tearDown(() => engine.close());

    Future<bool> send(double speed,
            {bool force = false, int? ask, bool startsPlaying = false}) =>
        sendRateWhenPlaying(
          speed: speed,
          current: engine.rate,
          playing: engine.playing,
          playingStream: engine.playingStream,
          force: force,
          startsPlaying: startsPlaying,
          stillWanted: () => ask == null || ask == engine.asks,
          setRate: engine.setRate,
        );

    test('an open that plays: 1x at once, before the first frame', () async {
      // A 2x film, then a live channel opens (play: true): not a moment at
      // 2x waiting for `playing`.
      engine.rate = 2.0;
      expect(await send(1.0, startsPlaying: true), isTrue);
      expect(engine.rates, [1.0]);
    });

    test('paused: held until it plays, then sent', () async {
      final sent = send(2.0, force: true);
      await Future<void>.delayed(Duration.zero);
      expect(engine.rates, isEmpty);
      expect(engine.playing, isFalse);
      engine.play();
      expect(await sent, isTrue);
      expect(engine.rates, [2.0]);
    });

    test('playing: sent at once', () async {
      engine.play();
      expect(await send(1.5), isTrue);
      expect(engine.rates, [1.5]);
    });

    test('a newer rate takes over a held one', () async {
      final older = send(2.0, force: true, ask: ++engine.asks);
      final newer = send(1.25, force: true, ask: ++engine.asks);
      engine.play();
      expect(await older, isFalse);
      expect(await newer, isTrue);
      expect(engine.rates, [1.25]);
    });

    test('closed before it played: nothing sent', () async {
      final sent = send(2.0, force: true);
      await engine.close();
      expect(await sent, isFalse);
      expect(engine.rates, isEmpty);
    });

    test('already at that rate: nothing, unless forced after a load', () async {
      engine.play();
      expect(await send(1.0), isFalse);
      expect(await send(1.0, force: true), isTrue);
      expect(engine.rates, [1.0]);
    });
  });
}

class _FakeEngine {
  final _playing = StreamController<bool>.broadcast();
  bool playing = false;
  double rate = 1.0;
  int asks = 0;
  final rates = <double>[];

  Stream<bool> get playingStream => _playing.stream;

  void play() {
    playing = true;
    _playing.add(true);
  }

  Future<void> setRate(double r) async {
    rates.add(r);
    rate = r;
    // AVPlayer: a rate starts a paused player.
    if (!playing) play();
  }

  Future<void> close() => _playing.close();
}
