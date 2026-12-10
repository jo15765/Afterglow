// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';

import 'package:media_kit/media_kit.dart';

import '../desktop_timeshift.dart';
import 'aether_player.dart';

/// Live pause & rewind on an AetherEngine player through the same
/// [DesktopTimeshift] as mpv: the engine keeps the channel itself (its DVR
/// window, asked for when the channel opens: `dvrSeconds` in
/// openDesktopStream), and this answers DesktopTimeshift's reads of mpv's
/// `demuxer-cache-state` from what the engine keeps
/// ([AetherPlayer.liveRange]), on the same position axis the player seeks
/// on. The cache options DesktopTimeshift sets are kept here and read back
/// unchanged (they mean nothing to the engine); there is no copy file, so
/// its size limit never applies (the engine keeps at most a quarter of the
/// free space, 2 GB).
class AetherTimeshiftMpv implements TimeshiftMpv {
  AetherTimeshiftMpv(this.player);

  final Player player;
  final Map<String, String> _values = {};

  AetherPlayer? get _aether {
    final p = player.platform;
    return p is AetherPlayer ? p : null;
  }

  @override
  Future<String> get(String name) async {
    if (name == 'demuxer-cache-state') {
      return cacheState(_aether?.liveRange.value);
    }
    return _values[name] ?? '';
  }

  @override
  Future<void> set(String name, String value) async => _values[name] = value;

  @override
  Future<void> seek(Duration to) => player.seek(to);

  @override
  Future<void> play() => player.play();

  @override
  Duration get position => player.state.position;

  @override
  bool get playing => player.state.playing;

  @override
  Stream<PlayerLog> get logs => player.stream.log;

  /// mpv's `demuxer-cache-state` for [range]: one seekable range and the
  /// newest moment ([MpvKeptRange.parse] reads it).
  static String cacheState(AetherLiveRange? range) {
    final start = range?.start, end = range?.end;
    if (range == null || start == null || end == null || end < start) {
      return '{}';
    }
    double s(Duration d) => d.inMicroseconds / 1e6;
    final edge = range.edge;
    return jsonEncode({
      'seekable-ranges': [
        {'start': s(start), 'end': s(end)}
      ],
      'cache-end': s(edge != null && edge > end ? edge : end),
    });
  }
}
