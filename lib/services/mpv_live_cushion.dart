// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

/// Settings > Playback > Live buffer > **Gradual** on the computer / iPhone /
/// Apple TV player (mpv), as Android's (`VideoPlayer.cushionTick` in the
/// vendored player).
///
/// IPTV servers send live .ts in bursts with 3-9 s of silence between them
/// (Blcktv measured on Android 2026-11-03; again 2026-11-28 from the owner's
/// PC: a chunk every ~4 s, 7-8 s gaps) and only at real-time speed once
/// they're at live, so the reserve a channel starts with never grows by
/// itself and every long gap empties it. Apple TV 1058 (LOG-RH94RB): Sky
/// Sports Football FHD drained 16 s -> 0 in its first minute, then froze;
/// Gradual played there "as Off" until now.
///
/// While the lowest buffer seen over the last minute is under [low], the
/// channel plays at [speed] (mpv keeps the pitch), which gains ~2.4 s of
/// reserve a minute without a visible wait; once the whole last minute
/// stayed above [ok], normal speed again. A stall counts as an empty buffer;
/// a viewer's pause isn't sampled. Never with audio passthrough (the
/// receiver can't change speed). Send log: `LiveCushion:`.
class MpvLiveCushion {
  MpvLiveCushion({
    required this.read,
    required this.write,
    this.label = 'player',
    void Function(String line)? log,
  }) : _log = log ?? ((line) => debugPrint(line));

  final Future<String> Function(String name) read;
  final Future<void> Function(String name, String value) write;
  String label;
  final void Function(String line) _log;

  static const speed = 0.96;
  static const low = 1.5;
  static const ok = 3.0;
  static const window = 60;
  static const every = Duration(seconds: 1);

  final List<double> _samples = [];
  bool _on = false;
  bool _slow = false;

  bool get slow => _slow;

  static final _byPlayer = Expando<MpvLiveCushion>('MpvLiveCushion');
  static final _timers = Expando<Timer>('MpvLiveCushionTimer');

  /// A channel opened on [player]: Gradual for a live one when the setting
  /// says so, off otherwise. Every open starts over (a new channel has no
  /// reserve yet).
  static void opened(Player player,
      {required bool live, required bool gradual, required String name}) {
    final native = player.platform;
    if (native is! NativePlayer) return;
    final cushion = _byPlayer[player] ??=
        MpvLiveCushion(read: native.getProperty, write: native.setProperty);
    cushion.label = name;
    unawaited(cushion.start(live && gradual));
    if (_timers[player] == null && live && gradual) {
      _timers[player] = Timer.periodic(every, (timer) async {
        if (native.disposed) {
          timer.cancel();
          return;
        }
        try {
          await cushion.tick();
        } catch (_) {
          timer.cancel();
          _timers[player] = null;
        }
      });
    }
  }

  /// Gradual on or off for the channel now playing.
  Future<void> start(bool on) async {
    _samples.clear();
    _on = on;
    if (_slow) {
      _slow = false;
      await write('speed', '1');
    }
  }

  Future<double?> _num(String name) async {
    try {
      return double.tryParse((await read(name)).trim());
    } catch (_) {
      return null;
    }
  }

  Future<bool> _yes(String name) async {
    try {
      return (await read(name)).trim() == 'yes';
    } catch (_) {
      return false;
    }
  }

  /// One sample (every second).
  Future<void> tick() async {
    if (!_on) return;
    // Passthrough: the receiver plays the bitstream at its own speed.
    String spdif;
    try {
      spdif = (await read('audio-spdif')).trim();
    } catch (_) {
      spdif = '';
    }
    if (spdif.isNotEmpty && spdif != 'no') {
      if (_slow) await _set(false, 'audio passthrough');
      return;
    }
    // The viewer paused: nothing to sample.
    if (await _yes('pause')) return;
    final stalled = await _yes('paused-for-cache');
    final buffered = stalled ? 0.0 : await _num('demuxer-cache-duration');
    if (buffered == null) return;
    _samples.add(buffered);
    if (_samples.length > window) _samples.removeAt(0);
    final lowest = _samples.reduce((a, b) => a < b ? a : b);
    if (!_slow && lowest < low) {
      await _set(true,
          'buffer down to ${lowest.toStringAsFixed(1)} s${stalled ? ' (stalled)' : ''}');
    } else if (_slow && _samples.length == window && lowest >= ok) {
      await _set(
          false, 'the last minute stayed above ${lowest.toStringAsFixed(1)} s');
    }
  }

  Future<void> _set(bool slow, String why) async {
    _slow = slow;
    await write('speed', slow ? '$speed' : '1');
    _log(
        'LiveCushion: "$label" ${slow ? 'plays at ${(speed * 100).round()} % to build a reserve' : 'back to normal speed'} ($why)');
  }
}
