// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

/// The Data pool's Rebuffers on computers / iPhone / Apple TV (GitHub #32,
/// ajama-1984: "how many times the playback buffer has run completely empty
/// during the current stream session"): how often mpv paused a playing
/// stream to refill its cache (`paused-for-cache`) and for how long. Android's
/// player counts its own (VideoPlayer.sessionStalls, StatsBridge `rebuffers`).
///
/// Pure rules, fed by [MpvRebuffers]: a stall counts once the stream has
/// really played ([idle] went `no`), never the first fill (Live buffer's
/// `cache-pause-initial` waits the same way), never within 2 s of a seek,
/// never while paused. Counted when it starts; [stallMs] includes a stall
/// still going on.
class RebufferCount {
  RebufferCount({int Function()? clock}) : _clock = clock ?? _stopwatch();

  static final _attached = Expando<RebufferCount>('rebufferCount');

  /// The count kept for [player] (any player object: an mpv [Player], another
  /// engine's), null when none is. The Data pool overlay and card ask here.
  static RebufferCount? of(Object player) => _attached[player];

  /// Keeps [count] for [player] ([MpvRebuffers.begin]; another engine feeds
  /// its own and attaches it the same way).
  static void attach(Object player, RebufferCount count) =>
      _attached[player] = count;

  static int Function() _stopwatch() {
    final w = Stopwatch()..start();
    return () => w.elapsedMilliseconds;
  }

  final int Function() _clock;

  int count = 0;
  int _stallMs = 0;
  int? _stallAt;
  bool _started = false;
  bool _idle = true;
  bool _sawIdle = true;
  bool _seeking = false;
  int? _seekAt;
  bool _paused = false;

  /// Stall time so far, a stall still going on included.
  int get stallMs => _stallMs + (_stallAt == null ? 0 : _clock() - _stallAt!);

  /// Another channel / file: 0 again, its first fill not counted.
  void reset() {
    count = 0;
    _stallMs = 0;
    _stallAt = null;
    _started = false;
    // Already idle (stopped, loading): the next `no` is this stream playing.
    _sawIdle = _idle;
  }

  /// mpv's `core-idle`: no = frames are being shown.
  void idle(bool value) {
    _idle = value;
    if (value) {
      _sawIdle = true;
    } else if (_sawIdle) {
      _started = true;
    }
  }

  /// mpv's `seeking`: its wait (and 2 s after it) isn't a rebuffer.
  void seeking(bool value) {
    _seeking = value;
    _seekAt = _clock();
  }

  /// The viewer's pause: no new stall, and a stall going on stops timing.
  void paused(bool value) {
    _paused = value;
    if (value) _end();
  }

  /// mpv's `paused-for-cache`.
  void cacheWait(bool value) {
    if (!value) {
      _end();
      return;
    }
    final now = _clock();
    if (!_started || _stallAt != null || _paused || _seeking) return;
    if (_seekAt != null && now - _seekAt! < 2000) return;
    _stallAt = now;
    count++;
  }

  void _end() {
    final at = _stallAt;
    if (at == null) return;
    _stallMs += _clock() - at;
    _stallAt = null;
  }
}

/// [RebufferCount] for one mpv [Player], watched for the player's whole life
/// so a stall while the overlay / card is closed counts too. Started by
/// `openDesktopStream`.
class MpvRebuffers {
  MpvRebuffers._();

  static final _keys = Expando<String>('mpvRebuffersKey');

  /// Before [player] opens [key] (a channel / file id): another key starts a
  /// new count; the same one (a reconnect, a reopen) carries on. Read it with
  /// [RebufferCount.of].
  static void begin(Player player, String key) {
    final native = player.platform;
    if (native is! NativePlayer) return;
    var count = RebufferCount.of(player);
    if (count == null) {
      count = RebufferCount();
      RebufferCount.attach(player, count);
      _keys[player] = key;
      unawaited(_watch(player, native, count));
      return;
    }
    if (_keys[player] != key) {
      _keys[player] = key;
      count.reset();
    }
  }

  static Future<void> _watch(
      Player player, NativePlayer native, RebufferCount count) async {
    count.paused(!player.state.playing);
    player.stream.playing.listen((p) => count.paused(!p));
    for (final (name, apply) in <(String, void Function(bool))>[
      ('core-idle', count.idle),
      ('seeking', count.seeking),
      ('paused-for-cache', count.cacheWait),
    ]) {
      try {
        await native.observeProperty(name, (v) async => apply(v == 'yes'));
      } catch (e) {
        // Disposed meanwhile, or already observed elsewhere.
        debugPrint('MpvRebuffers: not watching $name ($e)');
      }
    }
  }
}
