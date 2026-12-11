// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

class RebufferCount {
  RebufferCount({int Function()? clock}) : _clock = clock ?? _stopwatch();

  static final _attached = Expando<RebufferCount>('rebufferCount');

  static RebufferCount? of(Object player) => _attached[player];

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

  int get stallMs => _stallMs + (_stallAt == null ? 0 : _clock() - _stallAt!);

  void reset() {
    count = 0;
    _stallMs = 0;
    _stallAt = null;
    _started = false;

    _sawIdle = _idle;
  }

  void idle(bool value) {
    _idle = value;
    if (value) {
      _sawIdle = true;
    } else if (_sawIdle) {
      _started = true;
    }
  }

  void seeking(bool value) {
    _seeking = value;
    _seekAt = _clock();
  }

  void paused(bool value) {
    _paused = value;
    if (value) _end();
  }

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

class MpvRebuffers {
  MpvRebuffers._();

  static final _keys = Expando<String>('mpvRebuffersKey');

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

        debugPrint('MpvRebuffers: not watching $name ($e)');
      }
    }
  }
}
